# Security and provenance

Reviewed 2026-12-05 for the current app repository tree and the companion planning documents. This record tracks factual sources and distribution status; it is not legal clearance.

## Application and development materials

| Material | Origin/version evidence | Distribution status |
| --- | --- | --- |
| Swift package dependencies | `Package.swift` declares the app and test targets and no external Swift packages. No `Package.resolved`, submodules, vendored libraries, or standalone third-party binaries were found in the repository. | No third-party Swift package is shipped. |
| Apple APIs, fonts and symbols | Source imports AppKit/Foundation/Darwin and uses system font APIs and SF Symbols by name. No font files or icon/image payloads are bundled with the app target. | The app links operating-system frameworks and asks macOS for system resources; it does not redistribute those resource files. |
| Screenshots | `Screenshots/quick-notes.png` and `Screenshots/projects-board.png` are tracked documentation images; README describes them as fictional sample projects and notes. | Repository documentation only; not app bundle resources. Authorship and image-source history have not been independently established. |
| Demo artwork | `scripts/create-demo-workspace.swift` writes a small SVG sample at runtime. It is generated fixture content, not a checked-in app resource. | Not shipped in the app bundle. |
| Brand manual and embedded fonts | The planning repository contains `docs/follow-the-money-brand-manual.pdf`. The pinned audit inventory found 36 pages and 61 embedded font entries, including eight names labelled as trials. It found no accompanying applicable license/permission text. A font's trial-labelled name alone does not establish infringement or rights. | Development reference in the private planning repository; not copied into the app bundle. Redistribution rights remain unverified. |
| Repository tooling and experiments | Build/run/test scripts and experiments are stored in this repository. Historical build logs and screenshots are evidence/reference material, not runtime resources. | Development-only. Review paths, embedded files and metadata before sharing. |
| Gitleaks | Gitleaks v8.30.1 macOS arm64 release archive, SHA-256 `b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5`; installer source: [official v8.30.1 release](https://github.com/gitleaks/gitleaks/releases/tag/v8.30.1). The rules file extends the binary's built-in default rules without local allowlists. | Optional local developer tool downloaded to `~/Library/Caches/PressCockpit/tools/`; not committed and not included in the app. The release includes its license. |

No externally copied code snippet or its origin could be independently established from repository metadata alone. Absence of package declarations and vendored directories does not prove that every source line is original.

## Gitleaks license notice

The pinned Gitleaks source release identifies its license as MIT. Its exact applicable license text is retained here; the license is also supplied in the downloaded release archive.

```text
MIT License

Copyright (c) 2019 Zachary Rice

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Primary source: [Gitleaks v8.30.1 LICENSE](https://raw.githubusercontent.com/gitleaks/gitleaks/v8.30.1/LICENSE).

## Manual privacy review before sharing

Secret scanning covers recognized credential patterns in staged changes and outgoing Git history. It cannot establish that all secrets are absent, and it does not comprehensively detect personal data. Before sharing source, reports, or screenshots, manually inspect:

- absolute home, cloud-account and organization paths in source, documents, metadata and commit messages;
- private project names, notes, identifiers and business details;
- screenshots, including visible window chrome and text embedded in pixels;
- logs, test output and build metadata containing local paths or account details;
- embedded or attached PDFs, Office files, images, fonts and other documents.

The app repository remains private. No app license was selected or added by this audit. Do not treat this inventory as legal clearance for code, branding, fonts or screenshots.

## Owner evidence still needed

1. Who owns or authored the PressCockpit source and the two tracked screenshots, and are any code portions copied or adapted from another project? The repository history records contributors but does not by itself establish copyright ownership or snippet provenance.
2. Before redistributing the brand manual or any embedded font program, what written permission or applicable license covers the manual and each embedded font? The supplied planning PDF and its extracted text do not establish that evidence. No inference is made from the trial-labelled font names.
3. If distributing the application or source outside the private workspace is intended, what first-party license and brand/screenshot permissions should apply? No project license is selected here.
