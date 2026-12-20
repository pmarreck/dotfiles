// Browser model of group_with_count for at most 24 printable ASCII records.
// JS writes a newline-terminated buffer. Sort spans without modifying input.
unsigned char input[2048];
typedef struct { unsigned start, length, count; } Row;
static Row rows[25];

static int compare(Row a, Row b) {
    for (unsigned i = 0; i < a.length && i < b.length; ++i) {
        int d = input[a.start+i] - input[b.start+i];
        if (d) return d;
    }
    return (int)a.length - (int)b.length;
}

Row *group(unsigned size) {
    if (size > sizeof input) return 0;
    unsigned n = 0, start = 0;
    for (unsigned end = 0; end < size; ++end) {
        if (input[end] != '\n') continue;
        Row key = {start, end-start, 1};
        start = end+1;
        unsigned pos = 0;
        while (pos < n && compare(rows[pos], key) < 0) ++pos;
        if (pos < n && compare(rows[pos], key) == 0) {
            ++rows[pos].count;
        } else {
            if (n == 24) return 0;
            for (unsigned i = n; i > pos; --i) rows[i] = rows[i-1];
            rows[pos] = key;
            ++n;
        }
    }
    rows[n] = (Row){0};
    return rows;
}
