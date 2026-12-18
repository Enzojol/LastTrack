---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: 'shutdown arm'
match: "count:1"
---
