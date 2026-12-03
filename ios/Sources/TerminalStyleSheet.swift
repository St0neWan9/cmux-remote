import SwiftUI
import TermRemoteGhostty

/// Dedicated sheet for terminal mirror styling (font size, mobile reflow vs desktop grid, and 8 dark/light themes).
/// Presented as a sheet rather than an inline `Menu` so high-frequency terminal polling never causes menu flicker.
struct TerminalStyleSheet: View {
    @Bindable var themeStore: TerminalThemeStore
    @Environment(\.dismiss) private var dismiss

    private var palette: TerminalChromePalette { TerminalChromePalette(theme: themeStore.theme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    fontSizeSection
                    layoutSection
                    themeGridSection(
                        title: String(localized: "mirror.theme.dark_section"),
                        presets: GhosttyTerminalTheme.darkPresets
                    )
                    themeGridSection(
                        title: String(localized: "mirror.theme.light_section"),
                        presets: GhosttyTerminalTheme.lightPresets
                    )
                }
                .padding(16)
            }
            .background(palette.dockSurface.ignoresSafeArea())
            .navigationTitle(String(localized: "mirror.theme"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                    }
                    .accessibilityIdentifier("mirror.style.done")
                }
            }
        }
        .preferredColorScheme(palette.colorScheme)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var fontSizeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "mirror.font_size.section"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)
            HStack(spacing: 8) {
                ForEach(TerminalThemeStore.fontSizePresets, id: \.self) { size in
                    let selected = abs(themeStore.fontSize - size) < 0.5
                    Button {
                        themeStore.fontSize = size
                    } label: {
                        Text(verbatim: "\(Int(size)) pt")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? Color.white : palette.primaryInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(selected ? palette.brandBlue : palette.pillSurface, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "mirror.layout.section"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)
            HStack(spacing: 8) {
                layoutOption(
                    title: String(localized: "mirror.layout.reflow"),
                    symbol: "text.alignleft",
                    selected: themeStore.reflowEnabled
                ) {
                    themeStore.reflowEnabled = true
                }
                layoutOption(
                    title: String(localized: "mirror.layout.raw"),
                    symbol: "rectangle.grid.2x2",
                    selected: !themeStore.reflowEnabled
                ) {
                    themeStore.reflowEnabled = false
                }
            }
        }
    }

    private func layoutOption(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.white : palette.primaryInk)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(selected ? palette.brandBlue : palette.pillSurface, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func themeGridSection(title: String, presets: [GhosttyTerminalTheme]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(presets) { preset in
                    let selected = themeStore.theme.id == preset.id
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            themeStore.theme = preset
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 5) {
                                swatchDot(preset.ansiPalette.indices.contains(1) ? preset.ansiPalette[1] : preset.foreground)
                                swatchDot(preset.ansiPalette.indices.contains(2) ? preset.ansiPalette[2] : preset.foreground)
                                swatchDot(preset.ansiPalette.indices.contains(3) ? preset.ansiPalette[3] : preset.foreground)
                                swatchDot(preset.ansiPalette.indices.contains(4) ? preset.ansiPalette[4] : preset.cursor)
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(palette.brandBlue)
                                }
                            }
                            Text(verbatim: preset.displayName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TerminalChromePalette.color(preset.foreground))
                                .lineLimit(1)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TerminalChromePalette.color(preset.background), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(selected ? palette.brandBlue : palette.keyBorder, lineWidth: selected ? 2 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset.displayName)
                }
            }
        }
    }

    private func swatchDot(_ rgb: GhosttyRGB) -> some View {
        Circle()
            .fill(TerminalChromePalette.color(rgb))
            .frame(width: 9, height: 9)
    }
}
