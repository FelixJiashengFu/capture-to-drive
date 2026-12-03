import SwiftUI

@MainActor
struct UploadModeControls: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(spacing: 8) {
            UploadToggle(title: "导入后自动上传", isOn: $model.autoUpload)
            UploadToggle(title: "不在本机保留", isOn: $model.onlineOnly)
                .help("Google Drive 上传完成后，把截图设为“仅在线”，不占这台电脑的空间。")
        }
    }
}

private struct UploadToggle: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Toggle(title, isOn: $isOn).toggleStyle(GlassUploadToggleStyle())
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
            Toggle(title, isOn: $isOn)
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
