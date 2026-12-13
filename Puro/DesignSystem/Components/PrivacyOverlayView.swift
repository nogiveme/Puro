import SwiftUI

/// 退到后台或冷启动时的隐私遮罩：内容模糊 + 解锁入口。
struct PrivacyOverlayView: View {
    let manager: PrivacyManager

    @Environment(\.appAccent) private var accent

    var body: some View {
        ZStack {
            Color.appBackground
                .opacity(0.92)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.14))
                        .frame(width: 72, height: 72)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(accent)
                }

                Text("Puro 已锁定")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.top, 4)

                Text("资产数据已隐藏")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appSecondaryText)

                if let error = manager.lastError {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appNegative)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Button {
                    Task { await manager.unlock() }
                } label: {
                    HStack(spacing: 8) {
                        if manager.isAuthenticating {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(manager.isAuthenticating ? "验证中…" : "解锁 Puro")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(manager.isAuthenticating)
                .padding(.horizontal, 40)
                .padding(.top, 10)
            }
        }
        .contentShape(Rectangle())
    }
}

#Preview {
    PrivacyOverlayView(
        manager: PrivacyManager(
            defaults: .standard,
            biometricsProbe: { true },
            authenticator: { true }
        )
    )
    .environment(\.appAccent, AccentTheme.purple.color)
}
