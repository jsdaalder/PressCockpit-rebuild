# Editor comparison evidence

These are local synthetic-note measurements, not production targets. Product interpretation and open choices live in the companion planning project's BUILD_PLAN.md.

- `native-launch.json` and `markdown-launch.json`: five fresh-process trials per exact fixture size, release builds, first layout/readiness marker, sampled RSS and post-marker CPU. Filesystem caches were not flushed. Peak child RSS uses macOS rusage bytes; sampled RSS uses ps KiB.
- `native-editor.json`: release test-harness open, insertion/layout and scroll samples; twenty document cycles per size with autorelease/run-loop cleanup. Harness RSS is separate from app-process RSS.
- `markdown-test-summary.txt`: the first thin-adapter pass of the native safety suite. Several expectations concern native-only presentation; failures are not all library bugs. That pass used a fixed reading column; the final comparison build used full-width layout.
- `markdown-stress-limit.json`: the styled two-size/twenty-cycle stress run was interrupted after exceeding five minutes, so no completed candidate insertion/scroll distributions or twenty-cycle memory result exist.
- `swift-markdown-engine.patch.gz`: the final temporary adapter plus exact package resolution, against native baseline `7b94d72`. It uses a separate comparison bundle identity, the same NSDocument persistence, and the public SwiftUI wrapper. Patch applicability was checked on that baseline before later launcher fixes. The archive preserves the diff's intentional context whitespace; `rtk proxy gzip -dc Experiments/2026-11-11/swift-markdown-engine.patch.gz` displays it from the repository root. Use an isolated checkout at the baseline revision if reproducing it; it is not applied to the runnable package.

Pinned engine: 0.15.0, `f762ab7ec17472e6d3f3b652b97c747e507c66ec`. SwiftMath 1.7.3 (`fa8244ed032f4a1ade4cb0571bf87d2f1a9fd2d7`) was resolved by SwiftPM but its optional product was not linked. Only the `MarkdownEngine` product was used. The engine license is Apache-2.0; inspect its license/attributions before distributing any comparison build. No third-party source is copied into this repository.

The final native target has no editor dependency or runtime editor switch. Reproduce native measurements using the commands in the repository README. Real notes and the legacy source/runtime were not accessed by this experiment.
