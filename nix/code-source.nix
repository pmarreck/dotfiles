# The Nix check's source: the repository without the documentation no check
# reads, so a documentation edit leaves the check's derivation, and its cached
# result, unchanged (owner 2026-12-17). bin/src/documentation-rules holds the
# rules. bin/src/push_evidence_docs.lua, which the push gate and the code hash
# keying host test evidence use, reads the same file, and the check's build
# compares both sides over every path. A path the tree's .push-test-inputs
# declares stays in. Returns the filtered source and the relative paths it
# leaves out.
{ lib, root }:
let
  inherit (lib) any concatMap concatStringsSep elem filter hasInfix removePrefix splitString toLower toUpper;
  lines = text: splitString "\n" text;
  rules = lines (builtins.readFile (root + "/bin/src/documentation-rules"));
  values = kind: concatMap (line:
    let m = builtins.match "${kind} ([^ ]+)" line; in if m == null then [ ] else m) rules;
  extensions = values "extension";
  names = values "name";
  exact = values "exact";
  words = values "input-word";
  inputsFile = root + "/.push-test-inputs";
  inputLines = if builtins.pathExists inputsFile then lines (builtins.readFile inputsFile) else [ ];
  patterns = filter (p: p != "") (map (line: lib.trim (builtins.head (splitString "#" line))) inputLines);
  # A star matches within one path component, as in the push gate; everything
  # else is literal.
  globRegex = pattern: concatStringsSep "[^/]*" (map lib.escapeRegex (splitString "*" pattern));
  declared = path: any (pattern: builtins.match (globRegex pattern) path != null) patterns;
  documentation = path:
    let
      name = baseNameOf path;
      extension = builtins.match ".*\\.([^.]+)" name;
    in
    if elem name exact then true
    else if extension == null then elem (toUpper name) names
    else elem (toLower (builtins.head extension)) extensions
      && !(any (word: hasInfix word (toLower path)) words);
  excluded = path: documentation path && !(declared path);
  relative = path: removePrefix (toString root + "/") (toString path);
in
{
  source = lib.cleanSourceWith {
    src = root;
    name = "source";
    filter = path: type: type == "directory" || !(excluded (relative path));
  };
  excludedPaths = filter excluded (map relative (lib.filesystem.listFilesRecursive root));
}
