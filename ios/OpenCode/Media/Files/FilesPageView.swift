import ComposableArchitecture
import SwiftUI
import UIKit

/// The Files sheet: the session's folder, its folders and files, a search by
/// name, and the file viewer. Read only.
struct FilesPageView: View {
  @Bindable var store: StoreOf<FilesPageFeature>
  let onOpenFile: (AgentFileReference) -> Void

  var body: some View {
    NavigationStack(path: routes) {
      FilesPageFolder(store: store, path: store.state.root, onOpenFile: onOpenFile)
        .navigationDestination(for: String.self) { path in
          FilesPageFolder(store: store, path: path, onOpenFile: onOpenFile)
        }
    }
    .modifier(SheetGlassBackground())
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
    .accessibilityIdentifier("files-page")
    .screenName("Files")
    .task { store.send(.task) }
  }

  private var routes: Binding<[String]> {
    Binding(
      get: { store.state.routes },
      set: { store.send(.routesChanged($0)) }
    )
  }
}

/// One folder of the page. The root is the session's own folder, and the
/// stack never goes above it.
private struct FilesPageFolder: View {
  @Bindable var store: StoreOf<FilesPageFeature>
  let path: String
  let onOpenFile: (AgentFileReference) -> Void
  @Environment(\.dismiss) private var dismiss

  private var isRoot: Bool { path == store.state.root }
  private var rows: [FilesPageFeature.Row] { store.state.rows(for: path) }

  var body: some View {
    Group {
      if isRoot {
        content
          .searchable(text: $store.query, placement: .alwaysVisibleDrawer(), prompt: "Search Files")
      } else {
        content
      }
    }
    .navigationTitle(ServerPath.name(of: path))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbar }
    .task(id: path) { store.send(.folderAppeared(path)) }
  }

  private var content: some View {
    FilesPageList(
      rows: rows,
      onSelect: select,
      onAddToMessage: { store.send(.addToMessageTapped($0)) }
    )
    .overlay { status }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        Toggle("Show Hidden Files", isOn: $store.showsHidden)
          .accessibilityIdentifier("files-page-hidden")
      } label: {
        Image(systemName: "ellipsis.circle")
      }
      .accessibilityLabel("More")
      .accessibilityIdentifier("files-page-menu")
    }
    ToolbarItem(placement: .topBarTrailing) {
      Button(role: .close) { dismiss() }
        .accessibilityIdentifier("files-page-close")
    }
  }

  @ViewBuilder private var status: some View {
    if isRoot, store.state.hasSearchQuery {
      switch store.state.search {
      case .idle:
        EmptyView()
      case .searching:
        if rows.isEmpty { ProgressView().controlSize(.small) }
      case let .failed(message):
        unavailable("Couldn’t Search This Folder", message) { store.send(.searchRetryTapped) }
      case .results:
        if rows.isEmpty {
          ContentUnavailableView("No file with that name.", systemImage: "magnifyingglass")
            .accessibilityIdentifier("files-page-no-match")
        }
      }
    } else {
      switch store.state.listings[path] {
      case nil, .loading?:
        if store.state.slowLoads.contains(path) {
          ProgressView().controlSize(.small)
            .accessibilityIdentifier("files-page-loading")
        }
      case let .failed(message)?:
        unavailable("Couldn’t Open Folder", message) { store.send(.retryTapped) }
      case .loaded?:
        if rows.isEmpty {
          ContentUnavailableView("Nothing in this folder.", systemImage: "folder")
            .accessibilityIdentifier("files-page-empty")
        }
      }
    }
  }

  private func unavailable(_ title: String, _ message: String, retry: @escaping () -> Void) -> some View {
    ContentUnavailableView {
      Label(title, systemImage: "exclamationmark.triangle")
    } description: {
      Text(message)
    } actions: {
      Button("Try Again") { retry() }
        .openCodeSecondaryButton()
    }
    .accessibilityIdentifier("files-page-failed")
  }

  private func select(_ row: FilesPageFeature.Row) {
    switch row.kind {
    case .folder:
      store.send(.folderTapped(row.path))
    case .file, .hit:
      onOpenFile(AgentFileReference(path: row.path))
    }
  }
}

/// The page's list: flat rows with the system's highlight and separators
/// inset to the text, as a native list draws them; diffable by row, hosted
/// row leaves, selection through the delegate, and a file's long press menu.
private struct FilesPageList: UIViewRepresentable {
  var rows: [FilesPageFeature.Row]
  var onSelect: (FilesPageFeature.Row) -> Void
  var onAddToMessage: (FilesPageFeature.Row) -> Void

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> UICollectionView {
    var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
    configuration.showsSeparators = true
    configuration.backgroundColor = .clear
    let layout = UICollectionViewCompositionalLayout.list(using: configuration)
    let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    collectionView.backgroundColor = .clear
    collectionView.alwaysBounceVertical = true
    collectionView.delegate = context.coordinator
    collectionView.accessibilityIdentifier = "files-page-list"
    context.coordinator.configure(collectionView)
    context.coordinator.update(self)
    return collectionView
  }

  func updateUIView(_ collectionView: UICollectionView, context: Context) {
    context.coordinator.update(self)
  }

  @MainActor
  final class Coordinator: NSObject, UICollectionViewDelegate {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>?
    private var rowsByID: [String: FilesPageFeature.Row] = [:]
    private var order: [String] = []
    private var onSelect: (FilesPageFeature.Row) -> Void = { _ in }
    private var onAddToMessage: (FilesPageFeature.Row) -> Void = { _ in }

    func configure(_ collectionView: UICollectionView) {
      let registration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
        guard let self, let row = self.rowsByID[id] else { return }
        var content = UIListContentConfiguration.subtitleCell()
        content.text = row.name
        content.secondaryText = row.folder
        content.image = UIImage(systemName: Self.symbol(row))
        content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        content.imageProperties.tintColor = row.kind == .folder ? .tintColor : .secondaryLabel
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        cell.backgroundConfiguration = background
        cell.contentConfiguration = content
        cell.accessories = row.kind == .folder ? [.disclosureIndicator()] : []
        cell.accessibilityIdentifier = row.kind == .folder ? "files-page-folder" : "files-page-file"
      }
      dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { collectionView, indexPath, id in
        collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
      }
    }

    func update(_ list: FilesPageList) {
      onSelect = list.onSelect
      onAddToMessage = list.onAddToMessage
      let nextOrder = list.rows.map(\.id)
      let next = Dictionary(list.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      let changed = nextOrder.filter { id in rowsByID[id].map { $0 != next[id] } ?? false }
      guard nextOrder != order || !changed.isEmpty else { return }
      rowsByID = next
      var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
      snapshot.appendSections([0])
      snapshot.appendItems(nextOrder, toSection: 0)
      if !changed.isEmpty { snapshot.reconfigureItems(changed) }
      order = nextOrder
      dataSource?.apply(snapshot, animatingDifferences: false)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
      collectionView.deselectItem(at: indexPath, animated: true)
      guard let id = dataSource?.itemIdentifier(for: indexPath), let row = rowsByID[id] else { return }
      onSelect(row)
    }

    func collectionView(
      _ collectionView: UICollectionView,
      contextMenuConfigurationForItemAt indexPath: IndexPath,
      point: CGPoint
    ) -> UIContextMenuConfiguration? {
      guard let id = dataSource?.itemIdentifier(for: indexPath), let row = rowsByID[id], row.kind != .folder else { return nil }
      return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
        guard let self else { return nil }
        let add = UIAction(title: "Add to Message", image: UIImage(systemName: "text.bubble")) { [weak self] _ in
          self?.onAddToMessage(row)
        }
        return UIMenu(children: [add])
      }
    }

    private static func symbol(_ row: FilesPageFeature.Row) -> String {
      switch row.kind {
      case .folder: "folder"
      case .file, .hit: AgentFileReference(path: row.path).symbolName
      }
    }
  }
}
