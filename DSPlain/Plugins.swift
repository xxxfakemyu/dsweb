import SwiftUI

struct DSPlugin: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var code: String
    var enabled: Bool = true
}

final class PluginStore: ObservableObject {
    @Published var items: [DSPlugin] = [] {
        didSet { save() }
    }

    private let key = "qx.plugins.v1"

    init() { load() }

    private func load() {
        guard let d = UserDefaults.standard.data(forKey: key),
              let arr = try? JSONDecoder().decode([DSPlugin].self, from: d) else { return }
        items = arr
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(d, forKey: key)
        }
    }

    func add(name: String, code: String) {
        items.append(DSPlugin(name: name.isEmpty ? "未命名插件" : name, code: code, enabled: true))
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    var enabledCode: [String] {
        items.filter { $0.enabled && !$0.code.isEmpty }.map { $0.code }
    }
}

struct PluginListView: View {
    @ObservedObject var plugins: PluginStore
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var showFile = false

    var body: some View {
        List {
            Section(footer: Text("插件就是一段 JS，网页加载完自动执行。加个自定义 emoji、自动折叠长文、改快捷键都靠它。")) {
                if plugins.items.isEmpty {
                    Text("还没有插件").foregroundColor(.secondary)
                }
                ForEach(plugins.items) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(p.name).font(.system(size: 15, weight: .medium))
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { p.enabled },
                                set: { v in
                                    if let i = plugins.items.firstIndex(where: { $0.id == p.id }) {
                                        plugins.items[i].enabled = v
                                    }
                                }
                            ))
                            .labelsHidden()
                        }
                        Text(p.code.prefix(90).replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { plugins.remove(at: $0) }
            }
        }
        .navigationTitle("插件")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("粘贴代码添加") { showAdd = true }
                    Button("导入 .js 文件") { showFile = true }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            PluginEditor(plugins: plugins)
        }
        .sheet(isPresented: $showFile) {
            FilePicker(types: [.item], onPick: { url in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let code = try? String(contentsOf: url, encoding: .utf8) {
                    plugins.add(name: url.deletingPathExtension().lastPathComponent, code: code)
                } else if let data = try? Data(contentsOf: url),
                          let code = String(data: data, encoding: .utf8) {
                    plugins.add(name: url.deletingPathExtension().lastPathComponent, code: code)
                }
            })
        }
    }
}

struct PluginEditor: View {
    @ObservedObject var plugins: PluginStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var code = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                TextField("插件名字", text: $name)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                TextEditor(text: $code)
                    .font(.system(size: 12, design: .monospaced))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(white: 0.8), lineWidth: 0.6))
            }
            .padding(12)
            .navigationTitle("添加插件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        plugins.add(name: name, code: code)
                        dismiss()
                    }
                    .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
