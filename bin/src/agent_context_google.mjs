import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";

export function discoverGoogleContexts(project, geminiHome, agyHome, helpers) {
	const { statState, provider, unreadableProvider, makeRecord, sameProject, MAX_FILES, boundedJson, errorText, boundedJsonl, warning } = helpers;
	return { gemini: discoverGemini(project, geminiHome), agy: discoverAntigravity(project, agyHome) };

	function discoverAntigravity(project, home) {
		const index = path.join(home, "conversation_summaries.db");
		const state = statState(index);
		if (state.status === "missing") return provider("missing");
		if (state.status !== "present" || !state.stat.isFile()) return unreadableProvider("agy", index, state.error || new Error("not a regular file"));
		const result = provider();
		let database;
		try {
			database = new DatabaseSync(index, { readOnly: true });
			const rows = database.prepare(`SELECT conversation_id, workspace_uris, last_modified_time, parent_conversation_id, nesting_depth
				FROM conversation_summaries LIMIT ?`);
			let count = 0;
			for (const row of rows.iterate(MAX_FILES + 1)) {
				if (++count > MAX_FILES) throw new Error("Antigravity conversation limit exceeded");
				const uris = JSON.parse(row.workspace_uris);
				if (!Array.isArray(uris) || uris.length !== 1 || !uris[0]?.startsWith("file:")) continue;
				if (!sameProject(fileURLToPath(uris[0]), project)) continue;
				if (!/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(row.conversation_id)) continue;
				const file = path.join(home, "conversations", `${row.conversation_id}.db`);
				const record = makeRecord("agy", row.conversation_id, row.last_modified_time.replace(" ", "T"), file,
					["native summary workspace URI exact project match", "native summary activity timestamp"]);
				if (!record) { result._unknown_blocking = true; continue; }
				if (row.parent_conversation_id || row.nesting_depth > 0) {
					result.excluded_children.push({ ...record, reason: "subagent session is not an automatic root resume candidate" });
				} else if (statState(file).stat?.isFile()) result.candidates.push(record);
				else result._blocking.push(record);
			}
		} catch (error) {
			return unreadableProvider("agy", index, error);
		} finally {
			database?.close();
		}
		return result;
	}

	function discoverGemini(project, home) {
		const state = statState(home);
		if (state.status === "missing") return provider("missing");
		if (state.status === "unreadable" || !state.stat.isDirectory()) return unreadableProvider("gemini", home, state.error || new Error("not a directory"));
		const result = provider();
		const projectHash = crypto.createHash("sha256").update(project).digest("hex");
		const identifiers = new Set([projectHash]);
		const registryPath = path.join(home, "projects.json");
		const registryState = statState(registryPath);
		if (registryState.status === "present") {
			try {
				const registry = boundedJson(registryPath);
				if (!registry || typeof registry.projects !== "object" || Array.isArray(registry.projects)) throw new Error("invalid projects.json schema");
				for (const [registeredPath, identifier] of Object.entries(registry.projects)) {
					if (!sameProject(registeredPath, project)) continue;
					if (typeof identifier !== "string" || !/^[a-z0-9-]+$/.test(identifier)) throw new Error("invalid project identifier");
					const markerPath = path.join(home, "tmp", identifier, ".project_root");
					const markerState = statState(markerPath);
					if (markerState.status === "present" && fs.readFileSync(markerPath, "utf8").trim() !== project) throw new Error(`project marker contradicts registry: ${markerPath}`);
					identifiers.add(identifier);
				}
			} catch (error) {
				return unreadableProvider("gemini", registryPath, error);
			}
		} else if (registryState.status === "unreadable") {
			return unreadableProvider("gemini", registryPath, registryState.error);
		}
		let fileCount = 0;
		try {
			for (const identifier of identifiers) {
				const chats = path.join(home, "tmp", identifier, "chats");
				if (statState(chats).status !== "present") continue;
				for (const file of walkSessionFiles(chats, 1)) {
					fileCount += 1;
					if (fileCount > MAX_FILES) throw new Error(`file limit exceeded at ${chats}`);
					inspectGeminiSession(file, chats, projectHash, result);
				}
			}
		} catch (error) {
			return unreadableProvider("gemini", home, error);
		}
		return result;
	}

	function walkSessionFiles(directory, childDepth) {
		const files = [];
		for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
			const file = path.join(directory, entry.name);
			if (entry.isFile() && (entry.name.endsWith(".jsonl") || entry.name.endsWith(".json"))) files.push(file);
			else if (entry.isDirectory() && childDepth > 0) {
				for (const child of fs.readdirSync(file, { withFileTypes: true })) {
					if (child.isFile() && (child.name.endsWith(".jsonl") || child.name.endsWith(".json"))) files.push(path.join(file, child.name));
				}
			}
		}
		return files;
	}

	function inspectGeminiSession(file, chatsRoot, projectHash, result) {
		let records;
		try {
			if (file.endsWith(".json")) {
				const document = boundedJson(file);
				records = [document, ...(Array.isArray(document.messages) ? document.messages : [])];
			} else records = boundedJsonl(file).records;
		} catch (error) {
			result.warnings.push(warning("gemini", "gemini_session_unreadable", `Cannot read Gemini session: ${errorText(error)}`, { source_path: file }));
			result._unknown_blocking = true;
			return;
		}
		let metadata = records.find((record) => typeof record?.sessionId === "string" && typeof record?.projectHash === "string");
		if (!metadata) {
			result.warnings.push(warning("gemini", "gemini_session_metadata_missing", "Gemini session under an exact project identifier lacks native identity metadata.", { source_path: file }));
			result._unknown_blocking = true;
			return;
		}
		for (const record of records) {
			if (record?.$set && typeof record.$set === "object") metadata = { ...metadata, ...record.$set };
		}
		if (metadata.projectHash !== projectHash) {
			result.warnings.push(warning("gemini", "gemini_project_hash_mismatch", "Gemini session is stored under this project identifier, but its native project hash differs.", { session_id: metadata.sessionId, source_path: file }));
			return;
		}
		const record = makeRecord("gemini", metadata.sessionId, metadata.lastUpdated || metadata.startTime, file, ["SHA-256 native project hash exact match", "native session metadata timestamp"]);
		if (!record) return;
		const relative = path.relative(chatsRoot, file);
		const child = metadata.kind === "subagent" || relative.split(path.sep).length > 1;
		if (child) result.excluded_children.push({ ...record, reason: "subagent session is not an automatic root resume candidate" });
		else result.candidates.push(record);
	}
}
