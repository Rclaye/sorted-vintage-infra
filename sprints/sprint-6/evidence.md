# Sprint 6: evidence

Times are UTC. The Failure Lab breaks dev on purpose and asks whether the correlator names the right change. Each run's label (what broke, and what counts as right) is written before the fault goes in.

## T228: tuning runs

Tuning runs check the machinery and may change the ranker's settings. They count for no target; only held-out runs do (T230).

| Run | What was broken | Expected | First live verdict | Right? | Most recent deploy rule |
| --- | --- | --- | --- | --- | --- |
| `tuning-config-bff` | The dev BFF's Orders address, by a gitops change (no new image) | `bff`, `config_sync` | `bff`, `config_sync`, score 0.600; next candidate 0.176 | Yes | Right too |

Ranker settings so far: unchanged, `ranker_config_hash` `8bc8667f440a6188b45233659cdaae2cf1a442a4ca00fa8c85449518953a7a4e`. Not frozen yet (T229).

### Run 1: `tuning-config-bff`, 2026-12-25

| Moment | Time |
| --- | --- |
| Label written | 01:31:29 |
| Fault merged (gitops #174) | 01:41:54 |
| Fault live in dev | 01:48:12 |
| Trouble began, as the correlator worked it out | 01:49:58 |
| `CheckoutAvailabilityFastBurn` fired | 01:52:58 |
| Verdict | 01:52:59.68, 1.6 s after the alert |
| Rollback live (gitops #175) | 02:00:20 |
| Alert cleared, checkouts fine | by 02:05 |

- **The replay agrees:** the saved bundle gives the same verdict as the live run.
- **This run does not show the ranker beating the simple rule:** the bad change was also the most recent deploy, so "blame the latest deploy" gets it right too.
- **No help from logs:** the BFF logs no error when it can't reach Orders, so the log signal scored 0. Timing and the service map were enough.

Files: `scenarios/tuning/tuning-config-bff.label.json`, `.json` (the bundle) and `.verdict.json` (the live verdict).
