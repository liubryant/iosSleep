import SwiftUI
import WebKit

struct LegalTextView: View {
    let title: String
    let url: URL

    var body: some View {
        WebPageView(url: url)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .appEdgeSwipeBack()
    }
}

struct WebPageView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.allowsBackForwardNavigationGestures = true
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
    }
}

struct PrivacyAgreementView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var isChecked = false
    @State private var showMustCheckAlert = false
    @State private var showDisagreeAlert = false
    @State private var presentedLegal: LegalDestination?

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            GeometryReader { geometry in
            ScrollView {
            VStack(spacing: 20) {
                Text(SleepL10n.text("个人信息保护"))
                    .font(.title3.weight(.semibold))

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(SleepL10n.text("欢迎使用时光睡眠。我们非常重视您的个人信息与隐私保护。请您在使用前仔细阅读以下协议，了解我们如何为您提供睡眠监测、声音播放、HealthKit 数据同步等服务。"))
                            .padding(.top, 8)
                        HStack(spacing: 0) {
                            Button(SleepL10n.text("《用户协议》")) {
                                presentedLegal = .agreement
                            }
                            .foregroundStyle(.blue)

                            Text(SleepL10n.text(" 和 "))
                                .foregroundStyle(.primary)

                            Button(SleepL10n.text("《隐私政策》")) {
                                presentedLegal = .privacy
                            }
                            .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                        Text(SleepL10n.text("在您点击“同意并继续”前，我们不会主动请求麦克风、HealthKit 等敏感权限，也不会开始睡眠声音监测。"))
                        Text(SleepL10n.text("您可以点击上方蓝色协议名称查看完整内容。若您不同意相关条款，将无法继续使用本应用。"))
                    }
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 220, maxHeight: 320)

                Toggle(isOn: $isChecked) {
                    Text(SleepL10n.text("我已阅读并同意《用户协议》和《隐私政策》"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkboxLike)

                Button {
                    guard isChecked else {
                        showMustCheckAlert = true
                        return
                    }
                    settings.acceptAgreement()
                } label: {
                    Text(SleepL10n.text("同意并继续"))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .padding(.horizontal, 24)

                Button(SleepL10n.text("不同意")) {
                    showDisagreeAlert = true
                }
                .foregroundStyle(.secondary)
            }
            .padding(20)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .frame(maxWidth: 560)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            }
        }
        .sheet(item: $presentedLegal) { item in
            NavigationStack {
                LegalTextView(title: item.title, url: item.url)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(SleepL10n.text("关闭")) {
                                presentedLegal = nil
                            }
                        }
                    }
            }
        }
        .alert(SleepL10n.text("提示"), isPresented: $showMustCheckAlert) {
            Button(SleepL10n.text("知道了"), role: .cancel) {}
        } message: {
            Text(SleepL10n.text("请先阅读并勾选同意《用户协议》和《隐私政策》。"))
        }
        .alert(SleepL10n.text("提示"), isPresented: $showDisagreeAlert) {
            Button(SleepL10n.text("查看协议"), role: .cancel) {
                presentedLegal = .agreement
            }
            Button(SleepL10n.text("退出App"), role: .destructive) {
                exit(0)
            }
        } message: {
            Text(SleepL10n.text("您需要同意《用户协议》和《隐私政策》后才能使用时光睡眠。"))
        }
    }

}

private enum LegalDestination: Identifiable {
    case agreement
    case privacy

    var id: String {
        switch self {
        case .agreement: return "agreement"
        case .privacy: return "privacy"
        }
    }

    var title: String {
        switch self {
        case .agreement: return "用户协议"
        case .privacy: return "隐私政策"
        }
    }

    var url: URL {
        switch self {
        case .agreement: return LegalLinks.userAgreementURL
        case .privacy: return LegalLinks.privacyPolicyURL
        }
    }
}

enum LegalLinks {
    static let privacyPolicyURL = URL(string: "https://www.cjym123.cn/privacy_sleep.html")!
    static let userAgreementURL = URL(string: "https://www.cjym123.cn/agreement_sleep.html")!
}

private struct CheckboxLikeToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? .blue : .secondary)
                configuration.label
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

private extension ToggleStyle where Self == CheckboxLikeToggleStyle {
    static var checkboxLike: CheckboxLikeToggleStyle {
        CheckboxLikeToggleStyle()
    }
}
