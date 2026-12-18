---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: 'shutdown arm.*--action[ =]shutdown\b'
flags: m
---
