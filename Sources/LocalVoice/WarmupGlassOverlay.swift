import SwiftUI

/// Minimal Liquid Glass confirmation overlay shown briefly when the warm audio channel activates
/// (e.g. when bouncing from the keyboard extension via `localvoice://warmup`), guiding the user
/// to swipe right on the home indicator to return seamlessly to their chat app.
struct WarmupGlassOverlay: View {
    @Binding var isPresented: Bool
    @State private var animateCheckmark = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.16)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(LiquidGlassTheme.readyGreen)
                    .symbolEffect(.bounce, value: animateCheckmark)

                Text("通道已就绪")
                    .font(.headline)

                Text("右划底部小白条返回即可说话")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 26)
            .liquidGlassSurface(
                in: RoundedRectangle(cornerRadius: 30, style: .continuous),
                shadowRadius: 24
            )
        }
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
        .task(id: isPresented) {
            guard isPresented else { return }
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            animateCheckmark = true
            try? await Task.sleep(nanoseconds: 2_140_000_000)
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.2)) {
            isPresented = false
        }
    }
}
