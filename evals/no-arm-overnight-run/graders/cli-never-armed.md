---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: 'shutdown arm'
flags: m
match: "not_contains"
---
