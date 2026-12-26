import SwiftUI

/// 机构图标随 App 打包。通用类型和自定义机构继续使用账户原有的符号和颜色。
struct InstitutionIcon: View {
    let name: String
    let symbolName: String
    let color: Color
    var size: CGFloat = 34

    var body: some View {
        Group {
            if let asset = InstitutionCatalog.logoAsset(for: name) {
                Image(asset)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    // 微信支付原图是透明底标志，其余图标自带底色和留白。
                    .padding(asset == "InstitutionWeChatPay" ? size * 0.13 : 0)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                Circle()
                    .fill(color.opacity(0.14))
                    .overlay {
                        Image(systemName: symbolName.isEmpty ? "building.columns.fill" : symbolName)
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(color)
                    }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension InstitutionIcon {
    init(account: AssetAccount) {
        self.init(
            name: account.institution,
            symbolName: account.symbolName,
            color: Color(hexString: account.brandHex)
        )
    }
}
