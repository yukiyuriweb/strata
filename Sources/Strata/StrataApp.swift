import SwiftUI

@main
struct StrataApp: App {
    @State private var store = StrataStore()

    var body: some Scene {
        WindowGroup {
            MainWindowView(store: store)
                .onAppear {
                    store.refreshWorldMetadataIfNeeded()
                    store.startMonitoring()
                }
                .onDisappear {
                    store.stopMonitoring()
                }
        }
        .defaultSize(width: 1280, height: 820)
    }
}

struct MainWindowView: View {
    @Bindable var store: StrataStore

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
        } detail: {
            MapCanvasView(store: store)
                .navigationTitle(store.worldMetadata?.worldName ?? "Strata")
                .inspector(isPresented: $store.showInspector) {
                    InspectorView(store: store)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Picker(String(localized: "View Mode"), selection: $store.viewMode) {
                            Label(String(localized: "2D"), systemImage: "map")
                                .tag(MapViewMode.topDown2D)
                            Label(String(localized: "2.5D"), systemImage: "cube")
                                .tag(MapViewMode.isometric25D)
                        }
                        .pickerStyle(.segmented)
                        .help(String(localized: "Switch between 2D top-down and 2.5D isometric views"))

                        Button {
                            store.zoomBy(factor: 1.0 / 1.35)
                        } label: {
                            Label(String(localized: "Zoom Out"), systemImage: "minus.magnifyingglass")
                        }

                        Button {
                            store.zoomBy(factor: 1.35)
                        } label: {
                            Label(String(localized: "Zoom In"), systemImage: "plus.magnifyingglass")
                        }

                        Button {
                            store.recenterOnSpawn()
                        } label: {
                            Label(String(localized: "Go to Spawn"), systemImage: "scope")
                        }

                        Button {
                            store.showWorldSettingsSheet = true
                        } label: {
                            Label(String(localized: "World Settings"), systemImage: "folder")
                        }

                        Button {
                            store.showInspector.toggle()
                        } label: {
                            Label(String(localized: "Toggle Inspector"), systemImage: "sidebar.right")
                        }
                    }
                }
        }
        .sheet(isPresented: $store.showWorldSettingsSheet) {
            WorldSettingsSheet(store: store)
        }
    }
}
