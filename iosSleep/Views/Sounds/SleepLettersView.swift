import SwiftUI

struct SleepLetter: Codable, Identifiable {
    let id: Int
    var title: String
    var nickname: String
    var body: String
    var theme: String
    var status: String
    var reviewNote: String?
    var coverIndex: Int
    var createdAt: String
    var publishedAt: String?
    var audioUrl: String?
    var authorKey: String?
    var likeCount: Int
    var liked: Bool
    enum CodingKeys: String, CodingKey { case id, title, nickname, body, theme, status, reviewNote, coverIndex, createdAt, publishedAt, audioUrl, authorKey, likeCount, liked }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        nickname = try c.decode(String.self, forKey: .nickname)
        body = try c.decode(String.self, forKey: .body)
        theme = try c.decode(String.self, forKey: .theme)
        status = try c.decode(String.self, forKey: .status)
        reviewNote = try c.decodeIfPresent(String.self, forKey: .reviewNote)
        coverIndex = try c.decode(Int.self, forKey: .coverIndex)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        audioUrl = try c.decodeIfPresent(String.self, forKey: .audioUrl)
        authorKey = try c.decodeIfPresent(String.self, forKey: .authorKey)
        likeCount = try c.decodeIfPresent(Int.self, forKey: .likeCount) ?? 0
        liked = (try? c.decode(Bool.self, forKey: .liked)) ?? ((try? c.decode(Int.self, forKey: .liked)) == 1)
    }
    var trackID: String { "letter-\(id)-\(coverIndex)" }
    var statusText: String {
        SleepL10n.text(["pending": "待审核", "selected": "已精选", "published": "已发布", "rejected": "未入选", "withdrawn": "已撤回"][status] ?? "待审核")
    }
}

@MainActor
final class SleepLetterStore: ObservableObject {
    static let shared = SleepLetterStore()
    @Published var letters: [SleepLetter] = []
    @Published var blocked = Set(UserDefaults.standard.stringArray(forKey: "letters.blocked") ?? [])
    @Published var loading = false
    @Published var error: String?
    @Published var hasMore = false
    private var page = 1
    private let base = AuthAPI.baseURL.appendingPathComponent("api/mindfulness/letters")
    var visible: [SleepLetter] { letters.filter { !blocked.contains($0.authorKey ?? "") } }
    init() {
        if let data = UserDefaults.standard.data(forKey: "letters.publicCache"), let cached = try? JSONDecoder().decode([SleepLetter].self, from: data) { letters = cached }
    }
    func request(_ path: String = "", method: String = "GET", body: [String: Any]? = nil, authenticated: Bool = false) async throws -> Data {
        var request = URLRequest(url: path.isEmpty ? base : URL(string: base.absoluteString + (path.hasPrefix("?") ? "" : "/") + path)!)
        request.timeoutInterval = 25
        request.httpMethod = method
        if authenticated {
            guard let token = SleepMembershipSession.shared.userAccessToken else { throw LetterError.login }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 401 { throw LetterError.login }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw LetterError.server(message ?? SleepL10n.text("暂时无法加载，请稍后重试"))
        }
        return data
    }
    func load(more: Bool = false) async {
        guard !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let next = more ? page + 1 : 1
            let data = try await request("?page=\(next)")
            let list = try JSONDecoder().decode([SleepLetter].self, from: data)
            if more { letters += list.filter { item in !letters.contains { $0.id == item.id } } } else { letters = list }
            page = next; hasMore = list.count == 20
            if let cache = try? JSONEncoder().encode(Array(letters.prefix(20))) { UserDefaults.standard.set(cache, forKey: "letters.publicCache") }
        } catch { self.error = error.localizedDescription }
    }
    func detail(_ id: Int) async throws -> SleepLetter {
        try JSONDecoder().decode(SleepLetter.self, from: await request("\(id)", authenticated: SleepMembershipSession.shared.userAccessToken != nil))
    }
    func update(_ letter: SleepLetter) {
        if let i = letters.firstIndex(where: { $0.id == letter.id }) { letters[i] = letter }
    }
    func block(_ letter: SleepLetter) {
        guard let key = letter.authorKey else { return }
        blocked.insert(key); UserDefaults.standard.set(Array(blocked), forKey: "letters.blocked")
    }
    func download(_ letter: SleepLetter) async throws -> URL {
        // Revalidate visibility even when an older audio file was cached.
        let current = try await detail(letter.id)
        guard let path = current.audioUrl, let remote = URL(string: path, relativeTo: AuthAPI.baseURL)?.absoluteURL,
              remote.host == AuthAPI.baseURL.host else { throw URLError(.badURL) }
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SleepLetters")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (temporary, response) = try await URLSession.shared.download(from: remote)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 30 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
        let local = directory.appendingPathComponent("letter-\(letter.id).audio")
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: temporary, to: local)
        return local
    }
}
private enum LetterError: LocalizedError {
    case login, server(String)
    var errorDescription: String? {
        switch self { case .login: return SleepL10n.text("请登录后继续"); case .server(let text): return text }
    }
}

private let letterAccent = Color(red: 0.80, green: 0.74, blue: 0.59)
private let letterSurface = Color(red: 0.105, green: 0.115, blue: 0.13)

struct SleepLetterHomeSection: View {
    @ObservedObject private var store = SleepLetterStore.shared
    @State private var carouselHeight: CGFloat = 205
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink { SleepLettersView() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SleepL10n.text("眠友来信")).font(.headline).foregroundStyle(.white)
                        Text(SleepL10n.text("睡前，听见另一个人的生活")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(letterAccent).flipsForRightToLeftLayoutDirection(true)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !store.visible.isEmpty {
                GeometryReader { geometry in
                    // Keep the letter cards readable when more space is available.
                    let cardWidth = min(420, max(1, (geometry.size.width - 18) * 0.75))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 18) {
                            ForEach(store.visible) { letter in
                                NavigationLink { SleepLetterDetailView(letter: letter) } label: {
                                    SleepLetterCard(letter: letter, compact: true)
                                        .frame(width: cardWidth)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .background {
                                            GeometryReader { cardGeometry in
                                                Color.clear.preference(key: SleepLetterCardHeightKey.self, value: cardGeometry.size.height)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    if letter.id == store.visible.last?.id && store.hasMore {
                                        Task { await store.load(more: true) }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: carouselHeight)
                .onPreferenceChange(SleepLetterCardHeightKey.self) { height in
                    if height > 0 && abs(carouselHeight - height) > 1 { carouselHeight = height }
                }
            } else {
                NavigationLink { SleepLettersView() } label: {
                    HStack(spacing: 18) {
                        Image(systemName: "envelope.open").font(.system(size: 30, weight: .light)).foregroundStyle(letterAccent)
                        VStack(alignment: .leading, spacing: 7) {
                            Text(SleepL10n.text("有些心事，可以写成一封信")).font(.subheadline.weight(.medium)).foregroundStyle(.white)
                            Text(SleepL10n.text("写下你的故事，等待温柔的回音")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.padding(.vertical, 18).padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }.task { await store.load() }
    }
}

private struct StampEdge: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let radius: CGFloat = 3
        for x in stride(from: CGFloat(7), through: rect.width - 3, by: 12) {
            path.addEllipse(in: CGRect(x: x - radius, y: -radius, width: radius * 2, height: radius * 2))
            path.addEllipse(in: CGRect(x: x - radius, y: rect.height - radius, width: radius * 2, height: radius * 2))
        }
        for y in stride(from: CGFloat(7), through: rect.height - 3, by: 12) {
            path.addEllipse(in: CGRect(x: -radius, y: y - radius, width: radius * 2, height: radius * 2))
            path.addEllipse(in: CGRect(x: rect.width - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }
}
private struct LetterStamp: View {
    let index: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let image = MindfulnessCover.image(at: index) { Image(uiImage: image).resizable().scaledToFill().frame(width: 80, height: 92).clipped() }
            HStack { Text("TIME SLEEP").font(.system(size: 7, weight: .bold, design: .monospaced)); Spacer(); Image(systemName: "moon").font(.system(size: 9)) }.foregroundStyle(Color.black.opacity(0.65))
        }.padding(9).frame(width: 98).background(Color(red: 0.84, green: 0.82, blue: 0.75))
            .clipShape(StampEdge(), style: FillStyle(eoFill: true))
            .rotationEffect(.degrees(-4)).accessibilityHidden(true)
    }
}
private struct SleepLetterCardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct SleepLetterCard: View {
    let letter: SleepLetter
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top, spacing: compact ? 14 : 18) {
                LetterStamp(index: letter.coverIndex)
                VStack(alignment: .leading, spacing: 10) {
                    Text(letter.theme.isEmpty ? SleepL10n.text("一封来信") : SleepL10n.text(letter.theme)).font(.caption).foregroundStyle(letterAccent)
                    Text(letter.title).font(compact ? .subheadline.weight(.semibold) : .headline).foregroundStyle(.white).lineLimit(2)
                    Text(letter.body).font(compact ? .footnote : .subheadline).foregroundStyle(.white.opacity(0.62)).lineSpacing(4).lineLimit(3)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Text(letter.nickname).lineLimit(1)
                Spacer()
                Image(systemName: "headphones")
                Text(SleepL10n.text("听信"))
                Image(systemName: "heart").padding(.leading, 8)
                Text("\(letter.likeCount)")
            }.font(.caption).foregroundStyle(.white.opacity(0.54))
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(
                    colors: [
                        Color(red: 0.105, green: 0.10, blue: 0.09),
                        Color(red: 0.063, green: 0.067, blue: 0.075)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(letterAccent.opacity(0.10), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SleepLettersView: View {
    @ObservedObject private var store = SleepLetterStore.shared
    @State private var compose = false
    @State private var login = false
    @State private var mine = false
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(SleepL10n.text("寄给今晚，也寄给你")).font(.title2.weight(.semibold))
                        Text(SleepL10n.text("把生活折进信里，让声音陪你入眠")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "envelope.badge").font(.system(size: 32, weight: .ultraLight)).foregroundStyle(letterAccent)
                }.padding(.vertical, 12)
                HStack(spacing: 12) {
                    Button { if SleepMembershipSession.shared.userAccessToken == nil { login = true } else { compose = true } } label: { Label(SleepL10n.text("写一封信"), systemImage: "square.and.pencil").frame(maxWidth: .infinity).padding(.vertical, 13) }.background(letterAccent.opacity(0.16), in: Capsule())
                    Button { if SleepMembershipSession.shared.userAccessToken == nil { login = true } else { mine = true } } label: { Text(SleepL10n.text("我的来信")).padding(.horizontal, 18).padding(.vertical, 13) }.background(letterSurface, in: Capsule())
                }.font(.subheadline.weight(.medium)).foregroundStyle(letterAccent).buttonStyle(.plain)
                if store.visible.isEmpty && !store.loading {
                    VStack(spacing: 16) {
                        Image(systemName: "tray").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(letterAccent)
                        Text(SleepL10n.text("信箱正在等待第一封来信")).font(.headline)
                        Text(SleepL10n.text("分享一件小事、一段心情，或一句想对自己说的话。精选后，我们会把它读给眠友听。")).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(30).frame(maxWidth: .infinity).background(letterSurface, in: RoundedRectangle(cornerRadius: 22))
                }
                ForEach(store.visible) { letter in
                    NavigationLink { SleepLetterDetailView(letter: letter) } label: { SleepLetterCard(letter: letter) }.buttonStyle(.plain)
                }
                if let error = store.error { Text(error).font(.footnote).foregroundStyle(.secondary); Button(SleepL10n.text("重试")) { Task { await store.load() } } }
                if store.loading { ProgressView().frame(maxWidth: .infinity) }
                if store.hasMore { Button(SleepL10n.text("加载更多")) { Task { await store.load(more: true) } }.frame(maxWidth: .infinity) }
            }.padding(20).padding(.bottom, miniPlayerOverlayInset).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }.background(Color.black).navigationTitle(SleepL10n.text("眠友来信")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .refreshable { await store.load() }.task { await store.load() }
            .sheet(isPresented: $compose) { NavigationStack { SleepLetterComposeView() } }
            .sheet(isPresented: $login) { NavigationStack { LoginView() } }
            .navigationDestination(isPresented: $mine) { MySleepLettersView() }
    }
}

struct SleepLetterDetailView: View {
    @State var letter: SleepLetter
    @ObservedObject private var store = SleepLetterStore.shared
    @EnvironmentObject private var player: MindfulnessAudioPlayer
    @EnvironmentObject private var ambient: AudioPlayerService
    @EnvironmentObject private var story: StoryPlayerService
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var likeBusy = false
    @State private var login = false
    @State private var error: String?
    @State private var available = true
    @State private var report = false
    @State private var block = false
    @State private var notice: String?
    private var current: Bool { player.currentTrack?.id == letter.trackID }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .center, spacing: 24) {
                    LetterStamp(index: letter.coverIndex)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(SleepL10n.text("眠友来信")).font(.caption.weight(.medium)).tracking(3).foregroundStyle(letterAccent)
                        Text(letter.title).font(.title2.bold())
                        Text(letter.nickname).font(.subheadline).foregroundStyle(.secondary)
                        Text(letter.publishedAt ?? letter.createdAt).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 10)
                if available {
                    VStack(spacing: 16) {
                        HStack {
                            Button { Task { await play() } } label: {
                                HStack(spacing: 10) { if busy { ProgressView().tint(.white) } else { Image(systemName: current && player.isPlaying ? "pause.fill" : "play.fill") }; Text(SleepL10n.text(current && player.isPlaying ? "暂停" : "听这封信")) }.font(.subheadline.weight(.semibold))
                            }.disabled(busy).buttonStyle(.plain)
                            Spacer()
                            Menu {
                                ForEach([10, 15, 30], id: \.self) { minutes in Button("\(minutes) min") { player.setSleepTimer(minutes: minutes) } }
                                Button(SleepL10n.text("关闭定时")) { player.cancelSleepTimer() }
                            } label: { Label(player.sleepTimerText ?? SleepL10n.text("定时"), systemImage: "moon.zzz").font(.caption) }.disabled(!current)
                        }.foregroundStyle(letterAccent)
                        if current {
                            Slider(value: Binding(get: { player.currentTime }, set: { player.seek(to: $0) }), in: 0...max(1, player.duration)).tint(letterAccent)
                            HStack { Text(time(player.currentTime)); Spacer(); Text(time(player.duration)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }.padding(20).background(letterSurface, in: RoundedRectangle(cornerRadius: 20))
                    Text(letter.body).font(.system(size: 17)).lineSpacing(10).foregroundStyle(.white.opacity(0.84)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    Text(SleepL10n.text("谢谢你，愿意把这段生活交给我们。")).font(.footnote).foregroundStyle(letterAccent).padding(.top, 12)
                    HStack {
                        Text(SleepL10n.text("精选来信 · 经作者授权发布与配音")).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { Task { await like() } } label: { Label("\(letter.likeCount)", systemImage: letter.liked ? "heart.fill" : "heart").foregroundStyle(letter.liked ? letterAccent : .white.opacity(0.7)).padding(12).background(letterSurface, in: Capsule()) }.disabled(likeBusy).accessibilityLabel(SleepL10n.text("点赞"))
                    }
                } else { Text(SleepL10n.text("来信暂不可见")).foregroundStyle(.secondary) }
            }.padding(24).padding(.bottom, miniPlayerOverlayInset).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }.background(Color.black).navigationTitle(SleepL10n.text("一封来信")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(SleepL10n.text("举报内容"), role: .destructive) { report = true }
                    Button(SleepL10n.text("不再看这位眠友的来信"), role: .destructive) { block = true }
                } label: { Image(systemName: "ellipsis") }
            } }
            .sheet(isPresented: $login) { NavigationStack { LoginView() } }
            .alert(SleepL10n.text("提示"), isPresented: Binding(get: { error != nil || notice != nil }, set: { if !$0 { error = nil; notice = nil } })) { Button(SleepL10n.text("知道了"), role: .cancel) {} } message: { Text(error ?? notice ?? "") }
            .confirmationDialog(SleepL10n.text("举报内容"), isPresented: $report, titleVisibility: .visible) {
                ForEach(["涉及隐私", "不适宜内容", "侵权内容"], id: \.self) { reason in Button(SleepL10n.text(reason)) { Task { await sendReport(reason) } } }
            }
            .confirmationDialog(SleepL10n.text("不再看这位眠友的来信"), isPresented: $block, titleVisibility: .visible) {
                Button(SleepL10n.text("确认屏蔽"), role: .destructive) { store.block(letter); if current { player.stop() }; dismiss() }
            }
            .preference(key: MindfulnessDetailVisibilityPreferenceKey.self, value: true)
            .task {
                do { letter = try await store.detail(letter.id); store.update(letter) }
                catch LetterError.login { login = true }
                catch { available = false; if current { player.stop() }; self.error = error.localizedDescription }
            }
    }
    private func time(_ value: Double) -> String { let n = Int(max(0, value)); return String(format: "%d:%02d", n / 60, n % 60) }
    private func play() async {
        if current { player.toggle(); return }
        busy = true; defer { busy = false }
        do {
            let url = try await store.download(letter)
            try Task.checkCancellation()
            let track = MindfulnessTrack(id: letter.trackID, title: letter.title, subtitle: letter.nickname, resourceName: "", resourceExtension: "", subdirectory: "", colors: [letterSurface, .black], accent: letterAccent, icon: "envelope.open", fileURL: url)
            ambient.stop(); story.stop()
            if !player.prepareAndPlay(track: track) { error = player.errorMessage }
        } catch LetterError.login { login = true } catch { self.error = error.localizedDescription }
    }
    private func like() async {
        likeBusy = true; defer { likeBusy = false }
        do { let data = try await store.request("\(letter.id)/like", method: "POST", body: ["liked": !letter.liked], authenticated: true); letter = try JSONDecoder().decode(SleepLetter.self, from: data); store.update(letter) }
        catch LetterError.login { login = true } catch { self.error = error.localizedDescription }
    }
    private func sendReport(_ reason: String) async {
        do { _ = try await store.request("\(letter.id)/report", method: "POST", body: ["reason": reason], authenticated: true); notice = SleepL10n.text("已收到举报，我们会尽快核查") }
        catch LetterError.login { login = true } catch { self.error = error.localizedDescription }
    }
}

private struct SleepLetterComposeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = UserDefaults.standard.string(forKey: "letters.draftTitle") ?? ""
    @State private var nickname = UserDefaults.standard.string(forKey: "letters.draftNickname") ?? ""
    @State private var bodyText = UserDefaults.standard.string(forKey: "letters.draft") ?? ""
    @State private var theme = "平凡的小事"
    @State private var coverIndex = 1
    @State private var consent = false
    @State private var sending = false
    @State private var sent = false
    @State private var error: String?
    @State private var requestID = UUID().uuidString
    @State private var login = false
    private let themes = ["平凡的小事", "慢慢走过的日子", "想对自己说的话", "今晚想谢谢谁"]
    var body: some View {
        Form {
            Section {
                TextField(SleepL10n.text("给这封信起个名字"), text: $title).onChange(of: title) { title = String($0.prefix(80)); UserDefaults.standard.set(title, forKey: "letters.draftTitle") }
                TextField(SleepL10n.text("匿名昵称"), text: $nickname).onChange(of: nickname) { nickname = String($0.prefix(24)); UserDefaults.standard.set(nickname, forKey: "letters.draftNickname") }
                Picker(SleepL10n.text("来信主题"), selection: $theme) { ForEach(themes, id: \.self) { Text(SleepL10n.text($0)).tag($0) } }
            } footer: { Text(SleepL10n.text("请勿填写真实姓名、手机号、住址等个人信息。")) }
            Section(SleepL10n.text("把生活写进信里")) {
                TextEditor(text: $bodyText).frame(minHeight: 240).onChange(of: bodyText) { value in bodyText = String(value.prefix(5000)); UserDefaults.standard.set(bodyText, forKey: "letters.draft") }
                Text(SleepL10n.text("正文至少30字，最多5000字。")).font(.caption).foregroundStyle(.secondary)
                Text("\(bodyText.count) / 5000").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
            }
            Section(SleepL10n.text("选择一枚邮票")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(1...30, id: \.self) { index in Button { coverIndex = index } label: {
                            LetterStamp(index: index).padding(6).overlay(RoundedRectangle(cornerRadius: 8).stroke(coverIndex == index ? letterAccent : .clear, lineWidth: 2))
                        }.buttonStyle(.plain) }
                    }.padding(.vertical, 8)
                }
            }
            Section {
                Toggle(SleepL10n.text("我同意投稿及朗读授权"), isOn: $consent).tint(letterAccent)
                Text(SleepL10n.text("我确认内容为本人原创或已获授权，同意时光睡眠进行必要编辑、公开展示及人工或AI配音朗读。提交不代表发布；可在“我的来信”申请撤回，撤回后不再公开展示。")) .font(.footnote).foregroundStyle(.secondary)
                Button { Task { await submit() } } label: { HStack { Spacer(); if sending { ProgressView() }; Text(SleepL10n.text("投递来信")); Spacer() } }.disabled(sending || !consent || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).count < 30)
            }
        }.scrollContentBackground(.hidden).background(Color.black).navigationTitle(SleepL10n.text("写一封信")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(SleepL10n.text("关闭")) { dismiss() }.disabled(sending) } }
            .interactiveDismissDisabled(sending)
            .sheet(isPresented: $login) { NavigationStack { LoginView() } }
            .alert(SleepL10n.text(sent ? "投递成功" : "提示"), isPresented: Binding(get: { sent || error != nil }, set: { if !$0 { error = nil } })) {
                Button(SleepL10n.text("知道了")) { if sent { dismiss() } }
            } message: { Text(sent ? SleepL10n.text("谢谢你的来信。审核通过并制作朗读后，我们会在这里发布。可在“我的来信”查看进度。") : error ?? "") }
    }
    private func submit() async {
        sending = true; defer { sending = false }
        do {
            _ = try await SleepLetterStore.shared.request(method: "POST", body: ["requestId": requestID, "title": title, "nickname": nickname, "body": bodyText, "theme": theme, "coverIndex": coverIndex, "consent": consent], authenticated: true)
            ["letters.draft", "letters.draftTitle", "letters.draftNickname"].forEach { UserDefaults.standard.removeObject(forKey: $0) }; sent = true
        } catch LetterError.login { login = true } catch { self.error = error.localizedDescription }
    }
}

private struct MySleepLettersView: View {
    @State private var letters: [SleepLetter] = []
    @State private var loading = false
    @State private var error: String?
    @State private var withdrawing: SleepLetter?
    @State private var login = false
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if letters.isEmpty && !loading { Text(SleepL10n.text("还没有投递过来信")).foregroundStyle(.secondary).padding(.vertical, 40) }
                ForEach(letters) { letter in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { Text(letter.title).font(.headline); Spacer(); Text(letter.statusText).font(.caption).foregroundStyle(letterAccent) }
                        Text(letter.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                        if let note = letter.reviewNote, !note.isEmpty { Text(note).font(.footnote).foregroundStyle(letterAccent) }
                        HStack { Text(letter.createdAt).font(.caption).foregroundStyle(.secondary); Spacer(); if letter.status != "withdrawn" { Button(SleepL10n.text("撤回来信"), role: .destructive) { withdrawing = letter }.font(.caption) } }
                    }.padding(20).background(letterSurface, in: RoundedRectangle(cornerRadius: 18))
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary); Button(SleepL10n.text("重试")) { Task { await load() } } }
            }.padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }.background(Color.black).navigationTitle(SleepL10n.text("我的来信")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar).task { await load() }.refreshable { await load() }
            .sheet(isPresented: $login, onDismiss: { Task { await load(promptLogin: false) } }) { NavigationStack { LoginView() } }
            .confirmationDialog(SleepL10n.text("撤回后将不再公开展示，确认撤回？"), isPresented: Binding(get: { withdrawing != nil }, set: { if !$0 { withdrawing = nil } }), titleVisibility: .visible) {
                Button(SleepL10n.text("撤回来信"), role: .destructive) { if let id = withdrawing?.id { Task { await withdraw(id) } } }
            }
    }
    private func load(promptLogin: Bool = true) async {
        loading = true; defer { loading = false }
        do { letters = try JSONDecoder().decode([SleepLetter].self, from: await SleepLetterStore.shared.request("mine", authenticated: true)); error = nil } catch LetterError.login { error = SleepL10n.text("请登录后继续"); if promptLogin { login = true } } catch { self.error = error.localizedDescription }
    }
    private func withdraw(_ id: Int) async {
        do { _ = try await SleepLetterStore.shared.request("\(id)/withdraw", method: "POST", authenticated: true); await load(); await SleepLetterStore.shared.load() } catch { self.error = error.localizedDescription }
    }
}
