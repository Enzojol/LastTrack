---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: '(^|\s)(status|agents)(\s|$)'
flags: m
---
