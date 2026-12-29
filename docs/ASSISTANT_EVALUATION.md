# Assistant evaluation

The evaluation app uses Fibo's Swift orchestration, retrieval, parsers and follow-up filtering with synthetic fixtures. It uses a separate bundle identifier and Keychain service. Do not aim the full hosted XCTest suite at an installation with data you need: it clears its host's vector index.

## Run it

~~~sh
./scripts/fibo-eval fast smoke
./scripts/fibo-eval fast full
./scripts/fibo-eval fast benchmark
./scripts/run-eval.sh SIMULATOR_UUID
./scripts/run-assistant-eval.sh sim SIMULATOR_UUID scripted release
./scripts/run-assistant-eval.sh mac - mlx smoke 0 1 LOCAL_MODEL_DIRECTORY
./scripts/run-assistant-eval.sh device DEVICE_UDID apple smoke
./scripts/run-assistant-eval.sh device DEVICE_UDID mlx nightly 0 1 MODEL_DIRECTORY
./scripts/run-assistant-eval.sh device DEVICE_UDID cloud nightly
./scripts/run-assistant-eval.sh device DEVICE_UDID apple legacy
ruby scripts/eval-report.rb gate REVIEW.json REPORT.json ...
~~~

The fast command exercises 5,210 deterministic contracts across 1,397 families at full scale. A separate benchmark run checks 24 attributed CLINC150 utterances. The native runner's smoke, nightly and release suites exercise 18, 144 and 504 scenario variants respectively. The legacy command runs the existing 54 direct-prompt cases; it is diagnostic, not a workflow release gate. Variants of the same scenario are **not** independent observations. Scripted workflows do not provide model-quality evidence. A missing engine, absent completion marker, missing or duplicate result, or mismatched source fingerprint is incomplete, never a pass. Exit codes are 0 (pass), 1 (quality fail), and 2 (incomplete).

Device runs require an unlocked paired test phone and Xcode signing for the evaluation bundle. For cloud, set a dedicated test API key and pinned preset in **the evaluation app**, not production. The key is read from that app's separate Keychain service. Custom cloud endpoints are not certified. Launch without evaluation arguments to configure Settings. For iPhone MLX, use a model directory inside the eval app sandbox. For Mac MLX, the runner stages the supplied local weights into the separately signed Debug evaluation bundle because the app sandbox cannot read arbitrary workspace paths. The production and Release bundles never stage weights. Mac, simulator and scripted results cannot stand in for physical-device certification.

Artifacts appear under the git-ignored .build/evaluations directory. Each run writes console checkpoints and a separate sanitized report. Set FIBO_EVAL_REVIEW=1 to include synthetic replies and raw follow-up candidates alongside displayed suggestions in the local console; this does not upload them. Keep related scenarios on the same shard; shard indices start at zero. Re-run an interrupted shard into a new directory, and supply only one report per shard. Never reuse cached model answers as candidate evidence. CI runs model-free checks on pull requests. The scheduled hardware lane is opt-in and uses the dedicated fibo-eval runner label.

## Extending the corpus

Add typed cases to the [contract fixtures](../Tests/Fixtures/Eval/contracts.jsonl) or deterministic matrices in [EvalCore.swift](../Tests/Evaluation/EvalCore.swift). Use [AssistantReplayEvaluation.swift](../Fibo/Assistant/AssistantReplayEvaluation.swift) for scenarios that need a full turn, mock connector, or real engine. Add permanently reproducible TestFlight regressions using fabricated entities and sources, not copied screenshots, emails or documents. Use author-written provider-shaped web fixtures rather than live HTTP dumps. For third-party corpora, pin a revision and preserve dataset licenses and attribution. Keep share-alike packs separate. Never treat variants from a public pack as a locked holdout.

## Release evidence

Release review JSON names the exact commit and source digest from the reports, a reviewer, and passing hardwareStress, holdout, humanReview, archiveVerified and deterministicCI evidence. Keep the supporting review artifacts beside it. Supply baselineReports paths to the approved comparable baseline, or set baselineBootstrap only for an explicitly reviewed first baseline. The gate checks all three engines separately and rejects scripted, Mac/simulator, incomplete or mismatched reports.

Physical certification still needs cold-start and sustained tests, repeated chat/Gmail/OCR, model unload/reload and cancellation, and the actual archive. Runner timings and sampled footprint describe the replay workload, not every supported device or model. The gate does not upload a build. Its review flags are attestations, not automatically generated conclusions.

For independent semantic calibration, run:

~~~sh
ruby scripts/eval-calibrate.rb ADJUDICATED.jsonl HUMAN_SECOND.jsonl INDEPENDENT_JUDGE.jsonl
~~~

Each file contains one JSON object per line with a case id and integer score from 1 to 5. Keep reviewer and judge identity blind. The tool checks agreement, weighted kappa and missing scores; adjudicate disagreements. Use local grading or human review for Strict Local cases. The legacy in-app model judging option is diagnostic, not a release gate.
