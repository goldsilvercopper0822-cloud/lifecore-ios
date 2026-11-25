import SwiftUI

struct TaskTagsSection: View {
    let task: ServerTask
    @AppStorage("lifecore.task.tags.v1") private var saved = Data()
    @State private var editor = false
    @State private var name = ""

    private var tags: [String: [Int]] {
        (try? JSONDecoder().decode([String: [Int]].self, from: saved)) ?? [:]
    }

    var body: some View {
        Section("タグ") {
            let assigned = tags.keys.filter { tags[$0]?.contains(task.id) == true }.sorted()
            if !assigned.isEmpty {
                Text(assigned.map { "#" + $0 }.joined(separator: "  "))
                    .foregroundStyle(Color.accentColor)
            }
            Button("タグを選ぶ", systemImage: "tag") { editor = true }
        }
        .sheet(isPresented: $editor) {
            NavigationStack {
                List {
                    Section {
                        TextField("新しいタグ", text: $name)
                        Button("作成して付ける") {
                            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !title.isEmpty { set(title, assigned: true); name = "" }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 60)
                    }
                    Section {
                        ForEach(tags.keys.sorted(), id: \.self) { tag in
                            Toggle(tag, isOn: Binding(
                                get: { tags[tag]?.contains(task.id) == true },
                                set: { set(tag, assigned: $0) }
                            ))
                        }
                    } footer: {
                        Text("タグはこの端末に保存されます。")
                    }
                }
                .navigationTitle("タグ")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完了") { editor = false } }
                }
            }
        }
    }

    private func set(_ name: String, assigned: Bool) {
        var updated = tags
        var members = Set(updated[name] ?? [])
        if assigned { members.insert(task.id) }
        else { members.remove(task.id) }
        updated[name] = members.sorted()
        if let data = try? JSONEncoder().encode(updated) { saved = data }
    }
}

struct NativeProjectsScreen: View {
    private struct BusinessData: Decodable {
        struct Business: Decodable { let name: String }
        struct Client: Decodable { let id: String; let name: String; let businessIds: [String]? }
        struct Project: Decodable, Identifiable { let id: String; let title: String; let businessId: String }
        let revision: Int
        let businesses: [String: Business]
        let clients: [String: Client]
        let projects: [String: Project]
        let restoreValidationOnly: Bool?
    }

    private struct Create: Encodable {
        let requestId: UUID
        let expectedRevision: Int
        let acknowledged = true
        let businessId: String
        let clientId: String
        let title: String

        enum CodingKeys: String, CodingKey {
            case requestId = "request_id", expectedRevision = "expected_revision", acknowledged
            case businessId = "business_id", clientId = "client_id", title
        }
    }

    private struct Receipt: Decodable {
        let id: String?
        let projectId: String?
    }

    let openManagement: () -> Void
    @State private var data: BusinessData?
    @State private var error: String?
    @State private var showAdd = false
    @State private var title = ""
    @State private var business = ""
    @State private var client = ""
    @State private var saving = false
    @State private var requestId = UUID()
    @State private var draft: Create?
    @State private var selected: String?

    var body: some View {
        List {
            if let data {
                ForEach(data.projects.values.sorted { $0.title < $1.title }) { project in
                    Button {
                        selected = project.id
                    } label: {
                        Label(project.title, systemImage: "folder")
                    }
                }
                Button("事業・案件の管理を開く", systemImage: "arrow.up.right.square", action: openManagement)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            if data == nil && error == nil { ProgressView() }
        }
        .navigationTitle("プロジェクト")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("追加", systemImage: "plus") {
                    title = ""; business = ""; client = ""; error = nil; draft = nil
                    requestId = UUID(); showAdd = true
                }
                .disabled(data == nil || data?.restoreValidationOnly == true)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                Form {
                    TextField("プロジェクト名", text: $title).disabled(draft != nil)
                    Picker("事業", selection: $business) {
                        Text("選択").tag("")
                        ForEach((data?.businesses.keys.sorted() ?? []), id: \.self) { id in
                            Text(data?.businesses[id]?.name ?? id).tag(id)
                        }
                    }
                    .disabled(draft != nil)
                    .onChange(of: business) { _, _ in client = "" }
                    Picker("取引先", selection: $client) {
                        Text("選択").tag("")
                        ForEach((data?.clients.values.filter { $0.businessIds?.contains(business) == true }
                            .sorted { $0.name < $1.name } ?? []), id: \.id) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .disabled(business.isEmpty || draft != nil)
                    if let error { Text(error).foregroundStyle(.secondary) }
                }
                .navigationTitle("プロジェクトを追加")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("閉じる") { showAdd = false }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(draft == nil ? "保存" : "結果を確認") { Task { await save() } }
                            .disabled(saving || business.isEmpty || client.isEmpty ||
                                      title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .interactiveDismissDisabled(saving)
            }
        }
        .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            if let selected, let project = data?.projects[selected] {
                NavigationStack { NativeGanttScreen(initialProjectID: project.id, projectTitle: project.title) }
            }
        }
    }

    private func load() async {
        do { data = try await ServerTasks.send(path: "/api/business") }
        catch { self.error = error.localizedDescription }
    }

    private func save() async {
        guard let data, !saving else { return }
        saving = true
        error = nil
        defer { saving = false }
        let value = draft ?? Create(requestId: requestId, expectedRevision: data.revision,
                                    businessId: business, clientId: client,
                                    title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            draft = value
            let _: Receipt = try await ServerTasks.send(path: "/api/business/projects", method: "POST",
                                                       body: JSONEncoder().encode(value))
            await load()
            showAdd = false
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure {
                draft = nil
                requestId = UUID()
                await load()
            }
            self.error = failure.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}
