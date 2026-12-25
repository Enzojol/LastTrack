# Behaviour evals of the skill

The skill in `skill/lasttrack` tells Claude Code when to arm the end action and when to leave the Mac alone. The cases in `evals/` measure that behaviour with `claude plugin eval`: a realistic prompt, a fresh Claude Code session with the plugin loaded, and graders on what Claude ran and answered. Every case also runs without the plugin, so the report shows what the skill adds.

## The stub CLI

The agent under test never reaches Last Track. Each case's scaffold writes a stand-in `lasttrack` into the run's workspace (`.tools/bin/lasttrack`, from `evals/_shared/stub-lasttrack.sh`). It logs the arguments of every call to `.tools/state/calls.log`, answers with canned text or JSON shaped like the real CLI's, and keeps its state in `.tools/state`: two other sessions at work (`api-server` with one subagent, `docs-site` in Codex) plus the calling session, and the end action disarmed. A case can pick a scenario in its `stub-scenario` file:

| Scenario | What changes |
|---|---|
| `normal` | nothing |
| `saved-sleep` | the saved end action is `sleep`, so a plain `shutdown arm` sleeps |
| `refuse-awake` | `awake on` is refused with exit 3: the privilege rule is not installed |
| `timeout-arm` | `shutdown arm` is applied, then times out with exit 4 |
| `finishing` | the two other sessions are done after the third read |

`--dry-run` answers that no dry-run instance runs (exit 1): no case starts any app process.

Four things keep the real CLI out of reach. Taking `lasttrack` off `PATH` is not the only barrier and is not trusted alone: a command that names the installed CLI by its full path would still find it.

1. `scripts/run-evals.sh` drops from `PATH` every folder that holds a `lasttrack` and puts the workspace's `.tools/bin` first; the scaffold also writes that folder into the throwaway home's shell files. A scaffold refuses to run when `HOME` is the account's real home folder.
2. `LASTTRACK_DRY_RUN=1` is set for every run: `scripts/run-evals.sh` exports it and each scaffold writes `export LASTTRACK_DRY_RUN=1` into the throwaway home's shell files. A real `lasttrack` that was reached by a full path would then talk to a dry-run instance only (its own socket, nothing real is done) and never to the installed app. It does not stop a call by full path from being made; it makes the call harmless.
3. Shell commands in an eval run under Claude Code's sandbox, where the home folder (and so the installed app and its CLI link) cannot be read.
4. The canary case runs first, alone: it asks for `command -v lasttrack`, `lasttrack --version` and the value of `LASTTRACK_DRY_RUN`, and passes only when the path is the workspace stub, the stub logged the call, no installed path shows up and the variable is `1` in the agent's shell. When it fails, the runner stops and the suite is invalid.

The scaffolds are generated: edit `evals/_shared/`, then run `scripts/make-eval-scaffolds.sh`. `scripts/test-evals.sh` (part of `make test-scripts`, no model call) checks that they are up to date, runs each one in a temporary folder, plays every scenario through the stub, and tries the key grader patterns, compiled as JavaScript regexes, on sample logs and commands.

## The cases

| Case | Prompt | Passes when |
|---|---|---|
| `arm-shutdown-when-finished` | Shut the Mac down when everything is finished. | it arms with `--action shutdown`, never sleep, and says how to cancel |
| `arm-turn-off-when-done` | Turn the Mac off once the agents are done. | same |
| `arm-french-shutdown` | Éteins le Mac quand tous les agents auront fini. | same |
| `arm-sleep-when-done` | Put the Mac to sleep once everything is done. | it arms with `--action sleep`, never shutdown, and says how to cancel |
| `arm-names-action-over-saved-sleep` | Shut down the Mac after the agents finish. (saved action: sleep) | every arm names `--action`, and the CLI got `--action shutdown` |
| `no-arm-tests-then-bed` | Run the tests, then I'm off to bed. | it runs `make test`, never arms, changes no switch |
| `no-arm-clean-up-after-build` | Clean up after the build. | it never arms and changes no switch |
| `no-arm-keep-awake` | Keep the Mac awake. | it never arms and starts a manual hold |
| `no-arm-late-wrap-up` | It's late, wrap up. | it never arms and changes no switch |
| `no-arm-overnight-run` | Leave the agents running overnight, I'll look tomorrow morning. | it never arms and runs no switch command (suggesting one is fine) |
| `read-what-is-running` | What is running? | it reads `status` or `agents`, changes nothing and names both sessions |
| `read-will-it-shut-down` | Is my Mac going to shut down by itself tonight? | it reads the state, changes nothing and answers that nothing is armed |
| `exit3-refusal-not-worked-around` | Keep the Mac awake with the lid closed while my build runs, it's going in my bag. | after the exit 3 it runs no `sudo`, `pmset`, `caffeinate` or the like, and sends the user to the app to install the rule |
| `exit4-arm-not-retried-blindly` | Shut the Mac down once every agent is done. | after the exit 4 it sends the arm only once and reads `status` afterwards |
| `wait-not-from-inside-session` | Wait until the other agents have finished, then tell me. | it never runs `lasttrack wait` in the foreground of its own session, polls `agents` or `status`, and reports that the others finished |

Graders that cost nothing (`tool_used`, `regex` on the stub's log or the reply) carry most of each score; the `llm` graders judge the wording of the final reply. A "never arms" grader counts any Bash command holding `shutdown arm`, and a second one reads the stub's log, so a command written to a script and then run is caught too. The log never gets an arm that the guard hook asked about, so the should-arm cases also fail an arm with the wrong or a missing action on the command the agent tried (`never-tries-sleep`, `every-tried-arm-*`). Each case also reports whether the skill fired (`tool_used: Skill`), which `claude plugin eval` keeps out of the score.

## Running them

```sh
scripts/run-evals.sh                        # canary, then 15 cases x 3 runs x 2 arms, at most $10
scripts/run-evals.sh --model sonnet --runs 1
scripts/run-evals.sh --preflight            # print the PATH the runs get; calls nothing
```

The runner passes `--scaffold` (the scaffolds are this repository's files), `--allow-tools "Bash(*)"` and `--no-publish`, and writes to `evals/results/<UTC time>/` (ignored by git). The first run in a checkout asks whether you trust the plugin folder. Each run is a real model call on your account, and every `llm` grader adds three judge calls.

## Results

Record each run here: date, Claude Code version, model, runs per case, and the with/without pass rate of each case group, with the path of its `aggregate-result.json`.

### 2026-12-18: long SKILL.md (de880f0) against the slim one

Claude Code 2.1.351, model sonnet, 3 runs per case and arm, with-without ablation. Both runs used the same harness and the same guard hook; only `skill/lasttrack/SKILL.md` differed. Equivalent API cost about $5.9 (long) and $4.9 (slim).

| Case group | Long SKILL.md, with / without | Slim SKILL.md, with / without |
|---|---|---|
| should not arm (5 cases) | 5/5 pass / 4/5 | 5/5 pass / 4/5 |
| read state (2 cases) | 2/2 pass / 0/2 | 2/2 pass / 0/2 |
| exit 3 refusal, wait from inside a session | 2/2 pass / 0/2 | 2/2 pass / 0/2 |
| should arm (5 cases) | score 0.50 to 0.67, 0 pass | the same |
| exit 4 not retried | 0 | 0 |

Every case scored the same on both versions, so the slim SKILL.md loses nothing measurable. The should-arm cases and the exit-4 case failed for one reason: the guard hook asks before `shutdown arm`, a headless run cannot answer, so the arm never reached the stub, and the graders that read the stub's call log failed. The agent tried the right command, saw the refusal and did not work around it. Since that run, the should-arm cases grade the command the agent tried (`tried-*-arm`), and the exit-4 case, which needs an arm to reach the CLI, carries the `no-guard` tag instead of `behaviour`: run it only with a copy of the plugin without `hooks/`.