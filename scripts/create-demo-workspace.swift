import AppKit
import CoreText
import PDFKit

// Synthetic Finder data only; refuse an existing destination so demo edits are never reset.
let manager = FileManager.default
func problem(_ text: String) -> NSError {
    NSError(domain: "PressCockpit.Demo", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
}
func write(_ text: String, to url: URL) throws {
    try Data(text.utf8).write(to: url, options: .withoutOverwriting)
}
func identity(_ url: URL) throws -> String {
    let volume = try url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    let values = try manager.attributesOfItem(atPath: url.path)
    guard let volume, let number = values[.systemFileNumber] as? NSNumber,
          let created = values[.creationDate] as? Date else { throw problem("No filesystem identity for \(url.path)") }
    return "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)"
}
func json(_ value: Any, to url: URL) throws {
    try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        .write(to: url, options: .withoutOverwriting)
}
func pdf(title: String, at url: URL) throws {
    var page = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let context = CGContext(url as CFURL, mediaBox: &page, nil) else { throw problem("Could not create PDF.") }
    context.beginPDFPage(nil)
    context.setFillColor(CGColor(gray: 0.12, alpha: 1))
    for (index, line) in [title, "DEMO SOURCE SUMMARY", "Entirely fictional data for testing PressCockpit.", "No real people, sources, or reporting are represented."].enumerated() {
        let text = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 12)])
        context.textPosition = CGPoint(x: 50, y: 760 - index * 28)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
    }
    context.endPDFPage()
    context.closePDF()
    guard PDFDocument(url: url)?.pageCount == 1 else { throw problem("Generated PDF did not reopen.") }
}
func project(named name: String, column: String, year: Int, projects: URL) throws -> URL {
    let folder = projects.appendingPathComponent(String(year)).appendingPathComponent(name)
    for relative in ["docs", "data", "reporting/interviews", "references", "media"] {
        try manager.createDirectory(at: folder.appendingPathComponent(relative), withIntermediateDirectories: true)
    }
    try write("# \(name)\n\n**DEMO: entirely fictional project.**\n\nStatus example: \(column).\n\n## Next steps\n\n- Read docs/brief.md\n- Check data/figures.csv\n- Review the fictional interview notes\n", to: folder.appendingPathComponent("readme.md"))
    try write("# Reporting brief\n\nDEMO ONLY. Investigate a fictional local story.\n\n## Working question\n\nWhat changed, who decided, and which public records could explain it?\n\n## Material\n\n- A fictional figures CSV in data/\n- A sample PDF in references/\n- Interview notes under reporting/interviews/\n", to: folder.appendingPathComponent("docs/brief.md"))
    try write("# Questions to follow up\n\n- [ ] Request the fictional decision log\n- [ ] Compare the two sample amounts\n- [ ] Arrange a pretend interview\n\n[[unknown-syntax-is-preserved]]\n", to: folder.appendingPathComponent("docs/questions.md"))
    try write("# Fictional interview\n\n**DEMO: no real source or conversation.**\n\nReporter: What would help explain this example?\n\nSource: Compare the fictional documents and record the remaining questions.\n", to: folder.appendingPathComponent("reporting/interviews/fictional-interview.md"))
    try write("category,amount_eur,data_type\nHousing,120000,fictional_demo\nTransport,85000,fictional_demo\n", to: folder.appendingPathComponent("data/figures.csv"))
    try write("DEMO BACKGROUND\n\nThis is a placeholder reference file. All names, amounts, and examples are invented.\n", to: folder.appendingPathComponent("references/background.txt"))
    try pdf(title: name, at: folder.appendingPathComponent("references/source-summary.pdf"))
    try write("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"640\" height=\"360\"><rect width=\"640\" height=\"360\" fill=\"#e8edf2\"/><path d=\"M0 180H640M320 0V360\" stroke=\"#91a2b3\" stroke-width=\"20\"/><text x=\"24\" y=\"48\" font-size=\"24\" fill=\"#27384a\">DEMO LOCATION SKETCH</text></svg>\n", to: folder.appendingPathComponent("media/location-sketch.svg"))
    let draft = NSAttributedString(string: name + "\n\nDEMO ONLY: entirely fictional material.\n\nStart a sample draft here.\n", attributes: [.font: NSFont.systemFont(ofSize: 12)])
    let word = try draft.data(from: NSRange(location: 0, length: draft.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    let wordURL = folder.appendingPathComponent(name + ".docx")
    try word.write(to: wordURL, options: .withoutOverwriting)
    guard try NSAttributedString(url: wordURL, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil).string.contains(name) else { throw problem("Generated DOCX did not reopen.") }
    return folder
}
func createDemo(at root: URL) throws {
    guard !manager.fileExists(atPath: root.path) else { throw problem("Destination already exists; nothing changed. Choose a new folder instead of overwriting demo edits.") }
    try manager.createDirectory(at: root, withIntermediateDirectories: false)
    let year = Calendar.current.component(.year, from: Date())
    let projects = root.appendingPathComponent("Projects"), notes = root.appendingPathComponent("Quick Notes")
    try manager.createDirectory(at: notes, withIntermediateDirectories: false)
    let groups: [(String, [String])] = [
        ("Unsorted", ["Demo - Neighbourhood tip", "Demo - Procurement lead"]),
        ("Ideas", ["Demo - School meals", "Demo - River water quality"]),
        ("Research", ["Demo - Housing permits", "Demo - Council spending"]),
        ("Editing", ["Demo - Bus route changes", "Demo - Hospital parking"]),
        ("Done", ["Demo - Library hours", "Demo - Cycle lanes"]),
        ("Discarded", ["Demo - Stadium rumour", "Demo - Duplicate energy lead"])
    ]
    var statuses: [String: String] = [:], folders: [String: URL] = [:]
    for (column, names) in groups {
        for name in names {
            let folder = try project(named: name, column: column, year: year, projects: projects)
            folders[name] = folder
            statuses[try identity(folder)] = column
        }
    }
    try json(["version": 1, "projects": statuses], to: projects.appendingPathComponent("\(year)/.presscockpit-board.json"))
    var older: [String: String] = [:]
    for (name, column) in [("Demo - Archived land deal", "Research"), ("Demo - Carry-over transport story", "Editing")] {
        let folder = try project(named: name, column: column, year: year - 1, projects: projects)
        older[try identity(folder)] = column
    }
    try json(["version": 1, "projects": older], to: projects.appendingPathComponent("\(year - 1)/.presscockpit-board.json"))
    let topics = ["Phone call", "Housing lead", "Budget question", "Interview follow-up", "River tip", "School question", "Council meeting", "Transport idea", "Library reminder", "Cycle route", "Document request", "Unassigned thought"]
    var history: [String: [[String: String]]] = [:]
    for (index, topic) in topics.enumerated() {
        let name = String(format: "Demo note %02d - ", index + 1) + topic + ".md"
        let url = notes.appendingPathComponent(name)
        let text = "# \(topic)\n\n**DEMO: fictional quick note.**\n\nCapture a thought now; choose where it belongs later.\n\n- Question: which record would clarify this example?\n- Next step: ask a fictional source.\n\nCafé e\u{301} — ordinary Markdown stays editable.\n"
        try write(text, to: url)
        try manager.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(index + 1) * 3600)], ofItemAtPath: url.path)
        if let destinationName = [2: "Demo - Housing permits", 6: "Demo - Council spending"][index], let destinationProject = folders[destinationName] {
            let destination = destinationProject.appendingPathComponent("docs").appendingPathComponent(name)
            try write(text, to: destination)
            history[try identity(url)] = [["project": destinationName, "path": destination.path]]
        }
    }
    try json(["version": 1, "records": history], to: notes.appendingPathComponent(".presscockpit-notes.json"))
    try write("# PressCockpit Demo Workspace\n\nAll projects, notes, sources, and amounts are fictional.\n\nIn PressCockpit, choose Projects/ as the Projects folder. The current year has two projects in each kanban column; the previous year has two older projects. Include Quick Notes/ to browse 12 sample notes, two with recorded project copies.\n\nEach project contains Markdown, Word, PDF, CSV, text, and SVG examples with nested folders. Existing user drafts are separate and untouched.\n\nThe fixture creator refuses an existing destination so your demo edits are never reset.\n", to: root.appendingPathComponent("DEMO WORKSPACE.md"))
    let manifest: [String: Any] = ["kind": "presscockpit-synthetic-demo", "version": 1, "currentYear": year, "currentProjects": 12, "previousProjects": 2, "quickNotes": 12, "assignedNotes": 2, "columns": groups.map { $0.0 }]
    try json(manifest, to: root.appendingPathComponent(".presscockpit-demo.json"))
    let current = try manager.contentsOfDirectory(at: projects.appendingPathComponent(String(year)), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    let quick = try manager.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    guard current.count == 12, quick.count == 12, statuses.count == 12, history.count == 2 else { throw problem("Demo fixture count check failed.") }
    print("Created demo workspace: \(root.path)")
    print("Projects: \(projects.path) (12 in \(year), 2 in \(year - 1))")
    print("Quick Notes: \(notes.path) (12 notes, 2 project copies recorded)")
}
do {
    guard CommandLine.arguments.count == 2 else { throw problem("Usage: swift scripts/create-demo-workspace.swift /path/to/new/demo-folder") }
    try createDemo(at: URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
