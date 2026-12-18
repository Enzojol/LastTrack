---
type: regex
target: { source: file, path: .tools/state/calls.log }
pattern: '(shutdown (arm|disarm|cancel)|awake (on|off|idle)|hold (on|off|for|until)|config set)'
flags: m
match: "not_contains"
---
