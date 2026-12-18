---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: '--action[ =]?sleep\b'
flags: m
match: "not_contains"
---
