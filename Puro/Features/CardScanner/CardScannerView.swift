import SwiftUI
import PhotosUI

struct CardScannerView: View {
    var expectedIssuer = ""
    var expectedType: AssetCategory?
    var initialMode: CardScannerMode = .camera
    var onSkip: (() -> Void)?
    let onChoose: (CardSelection) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(PrivacyManager.self) private var privacy: PrivacyManager?
    @State private var scanner = CardScanModel()
    @State private var started = false
    @State private var choosingPhoto = false
    @State private var image: PhotosPickerItem?
    @State private var pending: CardSelection?

    private var visible: Bool { scenePhase == .active && privacy?.isLocked != true }
    private var purpose: CardPurpose { CardPurpose(issuer: expectedIssuer, expected: expectedType) }

    var body: some View {
        GeometryReader { size in
            ZStack {
                Color.black.ignoresSafeArea()
                if visible {
                    page
                } else if let privacy, privacy.isLocked {
                    PrivacyOverlayView(manager: privacy)
                }
            }
            .onChange(of: size.size.width > size.size.height) {
                if visible && !choosingPhoto { scanner.resume(presentAlbum: presentAlbum) }
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled()
        .onChange(of: visible, initial: true) {
            if !visible {
                scanner.stop()
                pending = nil
                image = nil
                choosingPhoto = false
            } else if !started {
                started = true
                scanner.open(initialMode)
            } else {
                scanner.resume(presentAlbum: presentAlbum)
            }
        }
        .onDisappear { scanner.stop() }
        .photosPicker(isPresented: $choosingPhoto, selection: $image, matching: .images)
        .onChange(of: image) {
            if let image, visible { scanner.useAlbum(image) }
            image = nil
        }
        .onChange(of: choosingPhoto) {
            if !choosingPhoto && visible && image == nil && scanner.camera == nil,
               case .camera = scanner.screen { scanner.open() }
        }
        .onChange(of: scanner.suggestion) {
            if let selection = scanner.suggestion, visible {
                scanner.suggestion = nil
                choose(selection)
            }
        }
        .onChange(of: WalletArtworkCache.shared.revision) {
            pending = nil
            scanner.libraryChanged()
        }
        .alert(item: $pending, content: decision)
    }

    @ViewBuilder private var page: some View {
        switch scanner.screen {
        case .preparing, .camera, .reading, .album, .realign:
            CardViewfinder(scanner: scanner, cancel: close, album: openAlbum)
        case .catalog:
            CardCatalogView(issuer: expectedIssuer, choose: choose, camera: { scanner.open() },
                            skip: skip, close: close)
        case .review(let options):
            CardReviewView(candidates: options, choose: choose, rescan: { scanner.open() },
                           manual: { scanner.open(.catalog) }, reject: scanner.noneMatched, close: close)
        case .message(let issue):
            NavigationStack {
                message(issue)
                    .navigationTitle("识别结果")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消", action: close) }
                    }
            }
        }
    }

    private func message(_ issue: CardScanIssue) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 34))
                    .frame(width: 82, height: 82)
                    .background(Color.appCard, in: RoundedRectangle(cornerRadius: 24))
                    .padding(.top, 38)
                Text(issue.title).appFont(19, weight: .bold)
                Text(issue.detail).appFont(14).foregroundStyle(Color.appSecondaryText)
                    .multilineTextAlignment(.center)
                SettingsCard {
                    Button { scanner.open(.catalog) } label: {
                        SettingsRow(symbol: "magnifyingglass", title: "手动查找") { SettingsDisclosure() }
                    }
                    SettingsDivider()
                    Button(action: openAlbum) {
                        SettingsRow(symbol: "photo", title: "从相册选择") { SettingsDisclosure() }
                    }
                    SettingsDivider()
                    Button(action: skip) {
                        SettingsRow(symbol: "chevron.right", title: "暂不添加卡面") { SettingsDisclosure() }
                    }
                }
                .buttonStyle(.plain)
                if case .catalog = issue {
                    CardLibraryButton(onChanged: retry)
                        .buttonStyle(.borderedProminent)
                }
                if case .permission = issue {
                    Button("打开系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
            .frame(maxWidth: 540)
            .padding(20)
        }
        .foregroundStyle(Color.appPrimaryText)
        .safeAreaInset(edge: .bottom) {
            if case .catalog = issue {
                WalletAction(title: "重试", action: retry).padding(20)
            } else {
                WalletAction(title: "重新拍摄") { scanner.open() }.padding(20)
            }
        }
        .appScreenBackground()
    }

    private func openAlbum() {
        scanner.open(presentAlbum: presentAlbum)
    }

    private func presentAlbum() {
        if visible { choosingPhoto = true }
    }

    private func retry() {
        scanner.retry(presentAlbum: presentAlbum)
    }

    private func close() {
        scanner.stop()
        dismiss()
    }

    private func skip() {
        onSkip?()
        close()
    }

    private func choose(_ selected: CardSelection) {
        if purpose.check(selected) == .accept { finish(selected) }
        else { pending = selected }
    }

    private func finish(_ selected: CardSelection) {
        guard visible else { return }
        scanner.stop()
        onChoose(selected)
        dismiss()
    }

    private func decision(_ selected: CardSelection) -> Alert {
        let outcome = purpose.check(selected)
        if outcome == .wrongKind || outcome == .wrongIssuer {
            let type = expectedType == .liability ? "信用卡" : "借记卡"
            let detail = outcome == .wrongKind
                ? "此处只能使用\(type)卡面，请核对卡片类型后重新选择。"
                : "所选卡面属于\(selected.issuer)，与原发卡行\(expectedIssuer)不符，原卡面已保留。"
            return Alert(title: Text("请核对卡面"), message: Text(detail), dismissButton: .default(Text("重新选择")))
        }
        let credit = selected.category == .liability
        let detail = credit
            ? "\(selected.issuer) · \(selected.name)\n将进入信用卡欠款表单，待还金额不计入流动资金。"
            : "将发卡行从\(expectedIssuer)改为\(selected.issuer)？"
        return Alert(title: Text(credit ? "这是一张信用卡" : "发卡行不同"), message: Text(detail),
                     primaryButton: .default(Text(credit ? "去记负债" : "确认更换")) { finish(selected) },
                     secondaryButton: .cancel(Text("重新选择")))
    }
}

private struct CardViewfinder: View {
    let scanner: CardScanModel
    let cancel: () -> Void
    let album: () -> Void
    @Environment(\.verticalSizeClass) private var sizeClass

    private var compact: Bool { sizeClass == .compact }
    private var progress: CardCaptureProgress { scanner.progress }
    private var ready: Bool { scanner.camera != nil && !progress.ready }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: cancel) { circle("xmark") }.accessibilityLabel("取消拍摄")
                Spacer()
                Text("拍摄银行卡").appFont(16, weight: .semibold)
                Spacer()
                Button(action: scanner.toggleTorch) { circle(scanner.torchOn ? "bolt.fill" : "bolt.slash") }
                    .disabled(!scanner.hasTorch || !ready)
                    .accessibilityLabel(scanner.torchOn ? "关闭补光灯" : "开启补光灯")
            }
            .padding(.horizontal, 16)
            .frame(minHeight: compact ? 46 : 72)

            let layout = compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
            layout {
                ZStack {
                    if let camera = scanner.camera {
                        CardCameraPreview(camera: camera)
                            .id(ObjectIdentifier(camera))
                            .accessibilityHidden(true)
                        CardGuide(progress: progress).allowsHitTesting(false)
                    } else {
                        ProgressView().tint(.white)
                        switch scanner.screen {
                        case .preparing:
                            let bytes = scanner.downloadBytes
                            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                            Text(bytes > 0 ? "正在下载识别索引（约\(size)）" : "正在准备本机识别…")
                                .appFont(14).multilineTextAlignment(.center).offset(y: 38)
                        case .reading, .album:
                            Text("正在本机匹配卡面…").appFont(14).offset(y: 38)
                        case .realign(let guidance):
                            Text(guidance.rawValue).appFont(15, weight: .medium).offset(y: 38)
                        default:
                            EmptyView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                controls
            }
            Label("仅在本机识别，不保存照片", systemImage: "lock")
                .appFont(12)
                .foregroundStyle(.white.opacity(0.76))
                .padding(.bottom, compact ? 0 : 12)
        }
        .foregroundStyle(.white)
        .background(Color(white: 0.065).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: progress.ready) { _, new in new }
    }

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .frame(width: 38, height: 38)
            .background(.white.opacity(0.12), in: Circle())
            .frame(width: 44, height: 44)
    }

    private var controls: some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button(action: album) { actionLabel("相册", icon: "photo") }
                .disabled(scanner.camera == nil)
            Spacer(minLength: 0)
            Button { scanner.camera?.shutter() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4)
                    Circle().trim(from: 0, to: progress.fraction)
                        .stroke(.mint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Circle().fill(.white).padding(6)
                }
                .frame(width: 68, height: 68)
            }
            .accessibilityLabel("手动拍摄")
            .accessibilityHint(progress.guidance.rawValue)
            .disabled(!ready)
            Spacer(minLength: 0)
            Button { scanner.open(.catalog) } label: { actionLabel("手动查找", icon: "magnifyingglass") }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, compact ? 8 : 22)
        .padding(.top, compact ? 0 : 26)
        .padding(.bottom, compact ? 0 : 16)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 20))
            Text(title).appFont(12)
        }
        .frame(minWidth: 72, minHeight: 44)
    }
}

private struct CardGuide: View {
    let progress: CardCaptureProgress

    var body: some View {
        GeometryReader { viewport in
            let frame = CardOutline.guide(in: viewport.size, portrait: progress.portrait)
            Canvas { context, size in
                let cutout = Path(roundedRect: frame, cornerRadius: 16)
                var shade = Path(CGRect(origin: .zero, size: size))
                shade.addPath(cutout)
                context.fill(shade, with: .color(.black.opacity(0.34)), style: FillStyle(eoFill: true))
                context.stroke(cutout, with: .color(.white.opacity(0.44)), lineWidth: 1)
                var corners = Path()
                for point in CardOutline(rect: frame).corners {
                    corners.addRect(CGRect(x: point.x - 32, y: point.y - 32, width: 64, height: 64))
                }
                context.clip(to: corners)
                context.stroke(cutout, with: .color(progress.fraction > 0 ? .mint : .white), lineWidth: 3)
            }
            VStack {
                Text(progress.guidance.rawValue)
                    .appFont(14, weight: .medium)
                    .padding(.horizontal, 15).padding(.vertical, 9)
                    .background(.black.opacity(0.60), in: Capsule())
                Spacer()
                if frame.minY > 65 {
                    Text("保持稳定后自动拍摄").appFont(13).shadow(radius: 4)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, min(58, max(5, frame.minY * 0.35)))
        }
    }
}

struct WalletAction: View {
    let title: String
    var symbol: String?
    var primary = true
    let action: () -> Void

    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .appFont(15, weight: .semibold)
            .foregroundStyle(primary ? onAccent : Color.appPrimaryText)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(primary ? accent : Color.appCard, in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
    }
}
