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
    @Environment(\.colorScheme) private var systemColorScheme

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let doc = appState.activeDoc {
                ReaderScreen(document: doc)
                    .id(doc.sha256)
            } else {
                LibraryView()
            }

            if !appState.toastStack.isEmpty {
                VStack(alignment: .trailing, spacing: 8) {
                    ForEach(appState.toastStack) { item in
                        toastRow(item)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .padding(.trailing, 20)
                .padding(.bottom, 22)
            }

            if appState.settings.pdfBrightness < 0.999 {
                let veilOpacity = min(max(1.0 - appState.settings.pdfBrightness, 0.0), 0.55)
                Color.black
                    .opacity(veilOpacity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toastStack)
        .onAppear {
            appState.systemIsDark = (systemColorScheme == .dark)
        }
        .onChange(of: systemColorScheme) { _, newScheme in
            appState.systemIsDark = (newScheme == .dark)
        }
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

    private func toastRow(_ item: MudToastItem) -> some View {
        let accentBarColor = toastAccentColor(for: item)
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(accentBarColor)
                .frame(width: 3, height: 22)

            if item.isError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.theme.danger)
            }

            Text(item.message)
                .font(.callout.weight(.medium))
                .foregroundStyle(appState.theme.ink)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            Image(systemName: "doc.on.doc")
                .font(.caption2)
                .foregroundStyle(appState.theme.muted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 340, alignment: .leading)
        .background(
            item.isError ? appState.theme.dangerBg : appState.theme.surface,
            in: RoundedRectangle(cornerRadius: 9)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(item.isError ? appState.theme.danger.opacity(0.45) : appState.theme.borderColor, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(appState.theme.isDark ? 0.35 : 0.12), radius: 6, y: 2)
        .contentShape(Rectangle())
        .onTapGesture {
            appState.dismissToast(id: item.id, copyToClipboard: true)
        }
    }

    private func toastAccentColor(for item: MudToastItem) -> Color {
        if item.isError {
            return appState.theme.danger
        }
        switch item.kind {
        case "fold": return MudThemeRGB(hex: 0x389480).color
        case "translate": return MudThemeRGB(hex: 0x2F54EB).color
        case "annot": return MudThemeRGB(hex: 0xD48806).color
        case "outline": return MudThemeRGB(hex: 0x722ED1).color
        case "analysis": return MudThemeRGB(hex: 0x13C2C2).color
        case "chat": return MudThemeRGB(hex: 0x1677FF).color
        default: return appState.theme.accent
        }
    }
}
