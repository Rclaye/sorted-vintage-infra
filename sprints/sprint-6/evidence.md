# Sprint 6: evidence

Times are UTC. The Failure Lab breaks dev on purpose and asks whether the correlator names the right change. Each run's label (what broke, and what counts as right) is written before the fault goes in.

## T228: tuning runs

Tuning runs check the machinery and may change the ranker's settings. They count for no target; only held-out runs do (T230).

| Run | What was broken | Expected | First live verdict | Right? | Most recent deploy rule |
| --- | --- | --- | --- | --- | --- |
| `tuning-config-bff` | The dev BFF's Orders address, by a gitops change (no new image) | `bff`, `config_sync` | `bff`, `config_sync`, score 0.600; next candidate 0.176 | Yes | Right too |
| `tuning-bad-orders` | A new dev Orders image that answers 500 to every checkout | `orders`, `image_deploy`, version `c19a9cbb99d7` | `orders`, `config_sync`, version `b80e8d879aa4` (the old one), score 0.955 | **No** | Wrong too, for the same reason |
| `tuning-bad-orders-repeat` (extra) | Another new dev Orders image that answers 500 to every checkout, after the deploy event was fixed | `orders`, `image_deploy`, version `0a840680a78c` | `orders`, `image_deploy`, version `0a840680a78c`, score 0.971; no other candidate | Yes | Right too |
| `tuning-orders-stopped` | Dev Orders stopped by hand, no deploy in the last 90 minutes | `no_correlated_change` | `no_correlated_change` | Yes | Right too: no deploy to blame |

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

### Run 2: `tuning-bad-orders`, 2026-12-25, a miss

| Moment | Time |
| --- | --- |
| Label written | 01:53:24 |
| Fault merged (app #58) | 03:30:26 |
| Its version added to the label | 03:30:42 |
| Deploy merged (gitops #177) | 03:34:28 |
| Fault live in dev | 03:37:43 |
| Trouble began, as the correlator worked it out | 03:40:28 |
| `CheckoutAvailabilityFastBurn` fired | 03:40:58 |
| Verdict | 03:40:59.84, 1.8 s after the alert |
| Rollback merged (gitops #178) | 03:46:36 |
| Rollback live | 03:50:25 |
| Fast alert cleared, checkouts fine | by 03:55:06; the slow alert, which looks further back, by 04:20:12 |

- **What it got right:** the service, and the gitops commit that brought the fault in (`689ba34`). Orders was the only candidate.
- **What it got wrong:** the version and the kind of change. It called a new image a config change of the old one. The label asks for the bad release's version, so the run is a miss.
- **Cause:** Argo CD's deploy event, not the ranking. The event takes its version from the first image in the app's list of running images, which is in alphabetical order. While the old pod is still stopping, the list holds both images. The raw event in Loki has the old version (`b80e8d8…`) with the new gitops commit.
- **Seen on the next release:** the clean Orders image (`737077a…`, app #59) rolled out at 03:54 with the list read every second. Both images were in it when the event was sent. This time the new one came first, so the version was right by luck.
- **So any image release can be recorded wrongly,** depending on how the two versions sort. The rollback was too: it was recorded as another config change. The Grafana deploy markers read the same field.
- **Fix:** gitops #180, merged 03:57:11, takes the version from the image the sync deployed. Proven on real releases in the repeat below. This run stays a miss.
- **Logs helped here:** the new `KeyError` was seen as a new pattern, though filed under the wrong version for the same reason.

Files: `scenarios/tuning/tuning-bad-orders.label.json`, `.json` (the bundle) and `.verdict.json` (the live verdict).

### Repeat of run 2: `tuning-bad-orders-repeat`, 2026-12-25

An extra tuning run, to prove the fix (gitops #180). It replaces nothing: run 2 is still a miss.

| Moment | Time |
| --- | --- |
| Label written | 15:37:31 |
| Fault merged (app #60) | 16:39:15 |
| Its version added to the label | 16:39:21 |
| Deploy merged (gitops #181) | 16:42:33 |
| Fault live in dev | 16:45:43 |
| Trouble began, as the correlator worked it out | 16:47:28 |
| `CheckoutAvailabilityFastBurn` fired | 17:00:28 |
| Verdict | 17:00:30.22, 2.2 s after the alert |
| Rollback merged (gitops #182) | 17:02:42 |
| Rollback live | 17:05:34 |
| All checkout alerts cleared | by 17:07:36 |

- **The correlator was right:** the service, the version and the kind of change.
- **The fix was tested by the rollback, not by the bad release.** The old rule took the first running image. When the bad release went out, that was the new image anyway. When the rollback went live, both images were running with the bad one first, so the old rule would have named the wrong version. The event had the right one, `737077aa1c7b`, and was recorded as a rollback.
- **What differs from run 2:** the error text. The correlator counts an error as new only the first time it sees it, so the same text would have weakened the log signal. Same place, same effect.
- **The alert took 14 min 45 s to fire,** against 3 min 15 s in run 2. It needs more than 14.4% of the last hour's checkouts to fail. The verdict still dated the trouble to within two minutes of the release. The rollback was planned for 15 minutes after the fault if there was no alert; the alert came 15 seconds before that.
- **This run does not show the ranker beating the simple rule:** the bad release was also the latest deploy.

Files: `scenarios/tuning/tuning-bad-orders-repeat.label.json`, `.json` (the bundle) and `.verdict.json` (the live verdict).

### Run 3: `tuning-orders-stopped`, 2026-12-25

| Moment | Time |
| --- | --- |
| Label written | 02:07:52 |
| Dev Orders stopped by hand, Argo CD paused | 19:29:48 |
| Trouble began, as the correlator worked it out | 19:31:28 |
| `CheckoutAvailabilityFastBurn` fired | 19:39:58, 10 min 10 s after the fault |
| Verdict | 19:40:00.17, 2.1 s after the alert |
| Argo CD started again | 19:42:55 |
| Orders running again | 19:43:21 |
| All checkout alerts cleared | by 20:11:02 |

- **The correlator was right:** it blamed nothing.
- **The replay agrees:** the saved bundle gives the same verdict as the live run.
- **This was the easy form of the question.** No deploy fell in the 90 minutes before the alert, so there was no candidate. The last one, `orders` `28dfcc3b5193`, was 150 minutes old. The harder form, an innocent deploy inside the 90 minutes, is held-out run 7.
- **This run does not show the ranker beating the simple rule** either.
- **How it was broken:** Argo CD's controller was paused for the whole lab, prod included, for 13 min 7 s from the moment Orders was stopped, so that it would not start Orders again. Once it ran again it brought Orders back by itself.
- **Start time chosen for the traffic, not the answer:** dev traffic rises and falls over 2 hours, and the start was moved from 18:40 to about 19:30 UTC so the alert would come well inside the 25-minute limit.

Files: `scenarios/tuning/tuning-orders-stopped.label.json`, `.json` (the bundle) and `.verdict.json` (the live verdict).

In this bundle and the one of run 2's repeat, one RabbitMQ log line named a generated user. The name is replaced by `<generated-user>`; the replays are unchanged.
