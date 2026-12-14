import SwiftUI

// MARK: - Primary Pill Button (60 pt black pill + 44 pt amber circle with arrow)
struct PrimaryPillButton: View {
    let title: String
    var systemArrow: String = "arrow.right"
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.medium)
            action()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 8)

                ZStack {
                    Circle()
                        .fill(AutoJerTheme.accent)
                        .frame(width: 44, height: 44)

                    Image(systemName: systemArrow)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AutoJerTheme.ink)
                }
            }
            .padding(.leading, 22)
            .padding(.trailing, 8)
            .frame(height: 60)
            .background(
                Capsule(style: .continuous)
                    .fill(AutoJerTheme.ink.opacity(isDisabled ? 0.42 : 1.0))
            )
            .shadow(color: Color.black.opacity(isDisabled ? 0.0 : 0.12), radius: 14, x: 0, y: 6)
        }
        .buttonStyle(ScalePressButtonStyle())
        .disabled(isDisabled)
        .keyboardShortcut(.defaultAction)
    }
}

// MARK: - Standard White Card (22–28 pt continuous corners)
struct AutoJerCard<Content: View>: View {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 20
    var background: Color = AutoJerTheme.surface
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(AutoJerTheme.line, lineWidth: background == AutoJerTheme.surface ? 1 : 0)
            )
    }
}

// MARK: - Custom Segmented Control (Light & Dark Camera Variants)
struct AutoJerSegmentedControl<Option: Identifiable & Equatable>: View {
    enum Style {
        case light
        case cameraDark
    }

    let options: [Option]
    @Binding var selection: Option
    var style: Style = .light
    var isDisabled: Bool = false
    let labelProvider: (Option) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trackColor: Color {
        style == .light ? AutoJerTheme.track : AutoJerTheme.cameraTrack
    }

    private var activeFillColor: Color {
        style == .light ? AutoJerTheme.ink : Color.white
    }

    private var activeTextColor: Color {
        style == .light ? Color.white : AutoJerTheme.ink
    }

    private var inactiveTextColor: Color {
        style == .light ? AutoJerTheme.text2 : Color.white.opacity(0.78)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { option in
                let isSelected = (option == selection)
                Button {
                    guard !isDisabled, selection != option else { return }
                    Haptics.selection()
                    if reduceMotion {
                        selection = option
                    } else {
                        withAnimation(AutoJerTheme.snappySpring) {
                            selection = option
                        }
                    }
                } label: {
                    Text(labelProvider(option))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(isSelected ? activeTextColor : inactiveTextColor)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 38)
                        .padding(.horizontal, 10)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? activeFillColor : Color.clear)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(minHeight: 44)
        .background(
            Capsule(style: .continuous)
                .fill(trackColor)
        )
        .opacity(isDisabled ? 0.5 : 1.0)
    }
}

// MARK: - Custom Switch (Black #0D0E11 when ON, #D5D8DE when OFF)
struct AutoJerToggle: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            Haptics.selection()
            if reduceMotion {
                isOn.toggle()
            } else {
                withAnimation(AutoJerTheme.snappySpring) {
                    isOn.toggle()
                }
            }
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AutoJerTheme.ink)
                        .multilineTextAlignment(.leading)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(AutoJerTheme.text2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 8)

                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule(style: .continuous)
                        .fill(isOn ? AutoJerTheme.ink : AutoJerTheme.toggleOff)
                        .frame(width: 52, height: 32)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 26, height: 26)
                        .padding(3)
                        .shadow(color: .black.opacity(0.14), radius: 2, x: 0, y: 1)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "1" : "0")
    }
}

// MARK: - Standalone Switch Control (for inline rows)
struct AutoJerSwitchControl: View {
    let accessibilityLabel: String
    @Binding var isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            Haptics.selection()
            if reduceMotion {
                isOn.toggle()
            } else {
                withAnimation(AutoJerTheme.snappySpring) {
                    isOn.toggle()
                }
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? AutoJerTheme.ink : AutoJerTheme.toggleOff)
                    .frame(width: 52, height: 32)

                Circle()
                    .fill(Color.white)
                    .frame(width: 26, height: 26)
                    .padding(3)
                    .shadow(color: .black.opacity(0.14), radius: 2, x: 0, y: 1)
            }
            .frame(minWidth: 52, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isOn ? "1" : "0")
    }
}

// MARK: - Status Chip
struct StatusChip: View {
    enum Tone {
        case searching
        case success
        case error
        case neutral
        case onDarkSuccess
        case onDarkWarning
        case onDarkError
    }

    let text: String
    var systemImage: String? = nil
    var tone: Tone = .neutral

    private var backgroundColor: Color {
        switch tone {
        case .searching: return AutoJerTheme.amberSoftBg
        case .success: return AutoJerTheme.greenSoftBg
        case .error: return AutoJerTheme.redSoftBg
        case .neutral: return AutoJerTheme.chip
        case .onDarkSuccess: return AutoJerTheme.greenOnDark.opacity(0.18)
        case .onDarkWarning: return AutoJerTheme.accent.opacity(0.20)
        case .onDarkError: return AutoJerTheme.redOnDark.opacity(0.20)
        }
    }

    private var foregroundColor: Color {
        switch tone {
        case .searching: return AutoJerTheme.amberSoftText
        case .success: return AutoJerTheme.green
        case .error: return AutoJerTheme.red
        case .neutral: return AutoJerTheme.ink
        case .onDarkSuccess: return AutoJerTheme.greenOnDark
        case .onDarkWarning: return AutoJerTheme.accent
        case .onDarkError: return AutoJerTheme.redOnDark
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .bold))
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(backgroundColor)
        )
    }
}

// MARK: - Circular Progress Ring
struct CircularProgressRing: View {
    let progress: Double
    var size: CGFloat = 46
    var lineWidth: CGFloat = 4.5
    var accentColor: Color = AutoJerTheme.accent

    var body: some View {
        let clamped = min(max(progress, 0), 1)
        ZStack {
            Circle()
                .stroke(AutoJerTheme.track, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    accentColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            Text("\(Int((clamped * 100).rounded()))%")
                .font(.system(size: max(10, size * 0.24), weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AutoJerTheme.ink)
        }
        .frame(width: size, height: size)
    }
}
