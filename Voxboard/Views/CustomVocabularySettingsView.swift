import SwiftUI
import UniformTypeIdentifiers
import VoxboardShared

/// Words the user teaches Vox.md: the correct spelling plus what it gets
/// misheard as ("Fox MD" → "vox.md"). Applied to every new transcript,
/// whichever model produced it. The list imports and exports as CSV.
struct CustomVocabularySettingsView: View {
    @State private var vocabulary = CustomVocabularyStore.load()
    @State private var editing: EditorTarget?
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportDocument = CustomVocabularyCSVDocument(text: "")
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header

                if vocabulary.entries.isEmpty {
                    emptyCard
                } else {
                    entriesCard
                }

                Button {
                    editing = EditorTarget(entry: nil)
                } label: {
                    Label("Add Word", systemImage: "plus")
                }
                .buttonStyle(GeistButtonStyle(variant: .primary))
                .accessibilityIdentifier("vocabulary_add")

                HStack(spacing: 10) {
                    Button {
                        isImporting = true
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(GeistButtonStyle(variant: .secondary, size: .medium))
                    .accessibilityIdentifier("vocabulary_import")

                    Button {
                        exportDocument = CustomVocabularyCSVDocument(text: vocabulary.exportCSV())
                        isExporting = true
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(GeistButtonStyle(variant: .secondary, size: .medium))
                    .disabled(vocabulary.entries.isEmpty)
                    .accessibilityIdentifier("vocabulary_export")
                }

                if let message {
                    Text(message)
                        .font(Geist.caption())
                        .foregroundStyle(Geist.text)
                        .padding(.horizontal, 8)
                        .accessibilityIdentifier("vocabulary_message")
                }

                Text("Applies to new transcripts from every model. Import a CSV or text file with one word per line: the correct spelling, then what it is heard as, separated by commas.")
                    .font(Geist.caption())
                    .foregroundStyle(Geist.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Geist.bg.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Geist.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(item: $editing) { target in
            CustomVocabularyEntryEditor(
                entry: target.entry,
                onSave: save,
                onDelete: delete
            )
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.commaSeparatedText, .plainText, .text],
            allowsMultipleSelection: false
        ) { result in
            importFile(result)
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .commaSeparatedText,
            defaultFilename: String(localized: "Vox.md Vocabulary")
        ) { result in
            if case .success = result {
                message = String(localized: "Vocabulary exported")
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Vocabulary")
                .font(.custom("Geist-SemiBold", size: 34, relativeTo: .largeTitle))
                .tracking(-0.8)
                .foregroundStyle(Geist.text)
                .accessibilityAddTraits(.isHeader)
            Text("Teach Vox.md the words it gets wrong")
                .font(Geist.body(.callout))
                .foregroundStyle(Geist.muted)
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No words yet")
                .font(Geist.label(.body))
                .foregroundStyle(Geist.text)
            Text("Add a word with the spellings it comes out as. For example, “Fox MD” and “box dot” become “vox.md”.")
                .font(Geist.body(.callout))
                .foregroundStyle(Geist.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(VocabularyCard())
    }

    private var entriesCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(vocabulary.entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    GeistDivider().padding(.leading, 14)
                }
                entryRow(entry)
            }
        }
        .modifier(VocabularyCard())
    }

    private func entryRow(_ entry: CustomVocabularyEntry) -> some View {
        Button {
            editing = EditorTarget(entry: entry)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.term)
                        .font(Geist.label(.body))
                        .foregroundStyle(Geist.text)
                    Text(variantSummary(entry))
                        .font(Geist.mono(size: 11.5, relativeTo: .caption))
                        .foregroundStyle(Geist.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Geist.faint)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive) {
                delete(entry.id)
            }
        }
        .accessibilityIdentifier("vocabulary_entry_\(entry.term)")
    }

    private func variantSummary(_ entry: CustomVocabularyEntry) -> String {
        let variants = entry.normalizedVariants
        guard !variants.isEmpty else { return String(localized: "No variants") }
        return String(localized: "Heard as \(variants.joined(separator: " · "))")
    }

    // MARK: - Actions

    private func save(_ entry: CustomVocabularyEntry) {
        if let index = vocabulary.entries.firstIndex(where: { $0.id == entry.id }) {
            vocabulary.entries[index] = entry
        } else {
            vocabulary.merge([entry])
        }
        persist()
    }

    private func delete(_ id: UUID) {
        vocabulary.entries.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        CustomVocabularyStore.save(vocabulary)
        message = nil
    }

    private func importFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            message = String(localized: "That file could not be read.")
            return
        }
        let imported = CustomVocabulary.parse(text)
        guard !imported.isEmpty else {
            message = String(localized: "No words found in that file.")
            return
        }
        let summary = vocabulary.merge(imported)
        CustomVocabularyStore.save(vocabulary)
        message = Self.importMessage(summary)
    }

    /// "Added 2 new words · Updated 1 word · 3 skipped: the list is full."
    static func importMessage(_ summary: CustomVocabulary.MergeSummary) -> String {
        var parts: [String] = []
        if summary.added > 0 {
            parts.append(summary.added == 1
                ? String(localized: "Added 1 new word")
                : String(localized: "Added \(summary.added) new words"))
        }
        if summary.updated > 0 {
            parts.append(summary.updated == 1
                ? String(localized: "Updated 1 word")
                : String(localized: "Updated \(summary.updated) words"))
        }
        if summary.skippedAtLimit > 0 {
            parts.append(String(
                localized: "\(summary.skippedAtLimit) skipped: the list is full (\(CustomVocabulary.maximumEntryCount) words)"
            ))
        }
        return parts.joined(separator: " · ")
    }
}

private struct EditorTarget: Identifiable {
    let id = UUID()
    let entry: CustomVocabularyEntry?
}

private struct VocabularyCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Geist.card, in: RoundedRectangle(cornerRadius: Geist.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Geist.Radius.large, style: .continuous)
                    .stroke(Geist.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Geist.Radius.large, style: .continuous))
    }
}

// MARK: - Editor

private struct CustomVocabularyEntryEditor: View {
    let entry: CustomVocabularyEntry?
    let onSave: (CustomVocabularyEntry) -> Void
    let onDelete: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var term: String
    @State private var variants: String

    init(
        entry: CustomVocabularyEntry?,
        onSave: @escaping (CustomVocabularyEntry) -> Void,
        onDelete: @escaping (UUID) -> Void
    ) {
        self.entry = entry
        self.onSave = onSave
        self.onDelete = onDelete
        _term = State(initialValue: entry?.term ?? "")
        _variants = State(initialValue: entry?.variants.joined(separator: ", ") ?? "")
    }

    private var parsedVariants: [String] {
        variants.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var canSave: Bool {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && !CustomVocabularyEntry(term: trimmed, variants: parsedVariants).normalizedVariants.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("vox.md", text: $term)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("vocabulary_term_field")
                } header: {
                    Text("Correct spelling")
                }
                .listRowBackground(Geist.card)

                Section {
                    TextField("Fox MD, box dot", text: $variants, axis: .vertical)
                        .lineLimit(1...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("vocabulary_variants_field")
                } header: {
                    Text("Heard as")
                } footer: {
                    Text("Separate spellings with commas. Matching ignores capitalization and only replaces whole words.")
                }
                .listRowBackground(Geist.card)

                if let entry {
                    Section {
                        Button("Delete Word", role: .destructive) {
                            onDelete(entry.id)
                            dismiss()
                        }
                        .foregroundStyle(Geist.error)
                        .accessibilityIdentifier("vocabulary_delete")
                    }
                    .listRowBackground(Geist.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Geist.bg.ignoresSafeArea())
            .navigationTitle(entry == nil ? "Add Word" : "Edit Word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(CustomVocabularyEntry(
                            id: entry?.id ?? UUID(),
                            term: term.trimmingCharacters(in: .whitespacesAndNewlines),
                            variants: CustomVocabularyEntry(term: term, variants: parsedVariants).normalizedVariants
                        ))
                        dismiss()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("vocabulary_save")
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Save / Cancel: a Quick Capture launch must not discard the edit (#201).
        .keepsOpenOnFreshCapture()
    }
}

struct CustomVocabularyCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
