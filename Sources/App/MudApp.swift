import SwiftUI

@main
struct MudApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environmentObject(appState)
                .preferredColorScheme(appState.theme.colorScheme)
                .tint(appState.theme.accent)
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
        }
    }
}

private struct RootContainerView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let doc = appState.activeDoc {
                ReaderScreen(document: doc)
                    .id(doc.sha256)
            } else {
                LibraryView()
            }

            if let toast = appState.toastMessage {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 10))
                    .shadow(radius: 6)
                    .padding(24)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .onTapGesture { appState.toastMessage = nil }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toastMessage)
        .sheet(isPresented: $appState.showWhiteboard) {
            WhiteboardView()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showDictionary) {
            DictionarySheetView(initialQuery: appState.dictionaryQuery)
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showSettings) {
            SettingsView()
                .environmentObject(appState)
        }
    }
}
