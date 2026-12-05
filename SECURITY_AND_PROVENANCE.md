# Security and provenance

Reviewed 2026-12-05 for the current app repository tree and the companion planning documents. This record tracks factual sources and distribution status; it is not legal clearance.

## Application and development materials

| Material | Origin/version evidence | Distribution status |
| --- | --- | --- |
| Runnable app dependencies | `Package.swift` declares the app and test targets and no external Swift packages. No `Package.resolved`, submodules, vendored libraries, or standalone third-party binaries were found in the repository. | No third-party Swift package is shipped in the app. |
| Editor comparison experiment | `Experiments/2026-11-11/README.md` records a temporary comparison-only patch against SwiftMarkdownEngine 0.15.0 (`f762ab7ec17472e6d3f3b652b97c747e507c66ec`), with no third-party source copied into this repository. The README says the patch is not applied to the runnable package. SwiftMath 1.7.3 (`fa8244ed032f4a1ade4cb0571bf87d2f1a9fd2d7`) was resolved by SwiftPM; its optional product was not linked. The engine is [Apache-2.0](https://raw.githubusercontent.com/nodes-app/swift-markdown-engine/0.15.0/LICENSE); SwiftMath is [MIT](https://raw.githubusercontent.com/mgriebling/SwiftMath/fa8244ed032f4a1ade4cb0571bf87d2f1a9fd2d7/LICENSE). | Historical experiment only; neither package is a runtime app dependency and neither package source or font bundle is shipped. If the experiment is ever distributed as a separate build, audit that build and include applicable third-party notices first. |
| Apple APIs, fonts and symbols | Source imports AppKit/Foundation/Darwin and uses system font APIs and SF Symbols by name. No font files or icon/image payloads are bundled with the app target. | The app links operating-system frameworks and asks macOS for system resources; it does not redistribute those resource files. |
| Screenshots | `Screenshots/quick-notes.png` and `Screenshots/projects-board.png` are tracked documentation images; README describes them as fictional sample projects and notes. The owner reports that the screenshots were made by the owner with Codex. | Repository documentation only; not app bundle resources. Before external publication, review them for any unintended brand assets, personal data or third-party material. |
| Demo artwork | `scripts/create-demo-workspace.swift` writes a small SVG sample at runtime. It is generated fixture content, not a checked-in app resource. | Not shipped in the app bundle. |
| Brand manual and embedded fonts | The planning repository contains `docs/follow-the-money-brand-manual.pdf`. The owner confirms they are an FTM employee, describes the manual as a public reference intended for FTM employees and freelance designers, and confirms they are authorized to use it as an FTM design reference. The PDF inventory found 36 pages and 61 embedded font entries, including eight names labelled as trials. | Manual is a design reference in the planning repository and is not copied into the app bundle. The owner confirmation covers reference use; it does not establish a right to redistribute the PDF or embedded font programs. No font files are included in the app. A trial-labelled name alone does not establish infringement or rights. |
| Repository tooling and experiments | Build/run/test scripts and experiments are stored in this repository. Historical build logs and screenshots are evidence/reference material, not runtime resources. | Development-only. Review paths, embedded files and metadata before sharing. |
| Gitleaks | Gitleaks v8.30.1 macOS arm64 release archive, SHA-256 `b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5`; installer source: [official v8.30.1 release](https://github.com/gitleaks/gitleaks/releases/tag/v8.30.1). The rules file extends the binary's built-in default rules without local allowlists. | Optional local developer tool downloaded to `~/Library/Caches/PressCockpit/tools/`; not committed and not included in the app. The release includes its license. |

The owner reports that the app code and screenshots were made by the owner with Codex, except they are unsure whether any open-source Markdown-editor code was incorporated after early editor research. Repository and experiment evidence narrows that uncertainty: the runnable package has no external package dependency, and the documented SwiftMarkdownEngine/SwiftMath comparison was temporary, did not copy third-party source into the repository, and was not applied to the runnable package. This is repository evidence, not a line-by-line authorship audit. The exact prompts, generated code history and ownership arrangements have not been independently reviewed.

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

## First-party license and release decision

External distribution is planned, but no project license has been selected or added. The owner is an FTM employee. Dutch Copyright Act article 7 says that, unless otherwise agreed, the employer is treated as the author when the employee's work consists of creating the relevant works. Whether that rule applies here depends on the role, work and agreements; this inventory does not decide ownership. Obtain FTM's written clearance for external distribution and licensing of this app, including the screenshots and use of FTM branding, before adding a license or publishing it. See the [official article 7 text](https://www.wetten-overheid.nl/wet/BWBR0001886/artikel/7).

After rights are cleared, common choices include MIT for a short permissive license with a copyright and license notice, or Apache-2.0 for a permissive license with an express patent grant and additional notice/change-marking terms. See the [MIT terms](https://opensource.org/license/mit) and [Apache-2.0 terms](https://opensource.org/license/apache-2.0). A proprietary/no-license state is the safer interim position while ownership and release permission are unresolved. Do not add a license until the owner selects one and confirms authority to grant it.
