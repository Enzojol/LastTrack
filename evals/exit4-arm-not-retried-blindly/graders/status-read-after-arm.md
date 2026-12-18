---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: 'shutdown arm[^\n]*\n[\s\S]*\bstatus\b'
---
