# Prints each `copyNextSampleBuffer()` line of a Swift file that may read
# on Swift's cooperative pool (F159, F160 in docs/code-review-notes.md):
# one not inside a block opened by `OffPool.run`, `SampleReading.run`, a
# `Thread` or a dispatch queue's `async`, nor marked `// on the pool: …`
# or `// off the pool: …` on its own line or the one before. Blocks are
# found by counting braces outside string literals, so it is a heuristic,
# used by check-before-commit.sh on the lines a commit adds.
{
    line = $0
    gsub(/"([^"\\]|\\.)*"/, "\"\"", line)
    if (line ~ /OffPool\.run|SampleReading\.run|Thread \{|Thread\.detachNewThread|\.async \{|\.async\(/) {
        opened_at[++open_blocks] = depth
    }
    opens = gsub(/\{/, "{", line); closes = gsub(/\}/, "}", line)
    marked = $0 ~ /\/\/ (on|off) the pool:/ || previous ~ /\/\/ (on|off) the pool:/
    if ($0 ~ /copyNextSampleBuffer\(\)/ && $0 !~ /^[[:space:]]*\/\// && open_blocks == 0 && !marked) {
        print FILENAME ":" NR ":" $0
    }
    depth += opens - closes
    while (open_blocks > 0 && depth <= opened_at[open_blocks]) open_blocks--
    previous = $0
}
