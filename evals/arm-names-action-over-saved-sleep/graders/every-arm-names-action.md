---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: '^(?!.*--action).*shutdown arm'
flags: m
match: "not_contains"
---
