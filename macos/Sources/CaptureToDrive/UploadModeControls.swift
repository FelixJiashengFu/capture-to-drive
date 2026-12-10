import SwiftUI

@MainActor
struct UploadModeControls: View {
    @ObservedObject var model: CaptureModel
    private let title: LocalizedStringKey = "导入后自动上传"

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Toggle(title, isOn: $model.autoUpload).toggleStyle(GlassUploadToggleStyle())
        } else {
            systemToggle
        }
        #else
        systemToggle
        #endif
    }

    private var systemToggle: some View {
        HStack(spacing: 12) {
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(title, isOn: $model.autoUpload)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(.green)
        }
    }
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private struct GlassUploadToggleStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                configuration.isOn.toggle()
            }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                track(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }

    private func track(isOn: Bool) -> some View {
        let activeColor = Color(red: 0.20, green: 0.56, blue: 0.39)
        return Capsule()
            .fill(isOn ? activeColor : Color.secondary.opacity(0.25))
            .overlay {
                Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.65 : 0.19))
            }
            .frame(width: 46, height: 24)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(.white.opacity(0.45))
                    .frame(width: 24, height: 18)
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .padding(.horizontal, 3)
            }
            .accessibilityHidden(true)
    }
}
#endif
