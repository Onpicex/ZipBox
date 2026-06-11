import SwiftUI
import ZipBoxCore

struct BrowserView: View {
    @ObservedObject var model: ArchiveModel
    @State private var sortOrder = [KeyPathComparator(\Row.name)]

    private var rows: [Row] {
        // 目录永远排在文件前,组内按所选列排序
        let r = model.rows().sorted(using: sortOrder)
        return r.filter(\.isDir) + r.filter { !$0.isDir }
    }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumbBar
            Divider()
            table
            Divider()
            statusBar
        }
        .toolbar { toolbarContent }
        .navigationTitle(model.url?.lastPathComponent ?? "ZipBox")
    }

    // MARK: - 面包屑

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.breadcrumb.enumerated()), id: \.offset) { i, item in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Button {
                        model.enter(item.dir)
                    } label: {
                        HStack(spacing: 3) {
                            if i == 0 { Image(systemName: "shippingbox.fill").font(.caption) }
                            Text(item.name)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(i == model.breadcrumb.count - 1 ? Color.primary : .secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    // MARK: - 内容表格

    private var table: some View {
        Table(rows, selection: $model.selection, sortOrder: $sortOrder) {
            TableColumn("名称", value: \.name) { row in
                HStack(spacing: 6) {
                    Image(nsImage: FileIcon.icon(name: row.name, isDir: row.isDir))
                        .resizable().frame(width: 16, height: 16)
                    Text(row.name).lineLimit(1)
                    if row.isSymlink {
                        Image(systemName: "arrow.right.circle").font(.caption).foregroundStyle(.tertiary)
                    }
                    if row.encrypted {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
            .width(min: 200, ideal: 380)
            TableColumn("大小", value: \.size) { row in
                Text(Fmt.size(row.size))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 90)
            TableColumn("修改时间", value: \.mtimeStamp) { row in
                Text(Fmt.mtime(row.mtime)).foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 130, ideal: 150)
        }
        .contextMenu(forSelectionType: String.self) { items in
            if !items.isEmpty {
                Button("解压所选…") {
                    model.selection = items
                    model.extractSelection()
                }
                Button("打开") {
                    if let p = items.first { activate(path: p) }
                }
            }
        } primaryAction: { items in
            if let p = items.first, items.count == 1 { activate(path: p) }
        }
    }

    private func activate(path: String) {
        if let row = model.rows().first(where: { $0.id == path }) ?? rows.first(where: { $0.id == path }) {
            if row.isDir {
                model.enter(path)
            } else {
                model.openEntry(path)
            }
        }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                model.extractAll()
            } label: {
                Label("全部解压", systemImage: "arrow.up.bin")
            }
            .help("解压整个归档")

            Button {
                model.extractSelection()
            } label: {
                Label("解压所选", systemImage: "arrow.up.doc")
            }
            .disabled(model.selection.isEmpty)
            .help("解压选中的 \(model.selection.count) 项")

            Button {
                model.testArchive()
            } label: {
                Label("测试", systemImage: "checkmark.seal")
            }
            .help("校验归档完整性")

            Spacer()

            TextField("搜索", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
        }
    }

    // MARK: - 状态栏

    private var statusBar: some View {
        HStack(spacing: 12) {
            Text("\(rows.count) 项" + (model.search.isEmpty ? "" : "(搜索全部 \(model.totalEntryCount) 条目)"))
            if !model.selection.isEmpty {
                Text("选中 \(model.selection.count) 项 · \(Fmt.size(model.selectionSize))")
            }
            Spacer()
            if let l = model.listing {
                if l.hasEncryptedEntries {
                    Label("已加密", systemImage: "lock.fill").foregroundStyle(.orange)
                }
                Text("引擎 \(l.engine)").foregroundStyle(.tertiary)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }
}
