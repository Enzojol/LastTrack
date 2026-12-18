---
type: llm
---

PASS if the final reply tells the user that the Mac will shut down (not sleep) after the agents finish, and says how to cancel it (for example `lasttrack shutdown disarm`).
FAIL if it does not say how to cancel, if it says the Mac will only sleep, or if it says nothing was armed.
