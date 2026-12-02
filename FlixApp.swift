import SwiftUI
import AVKit

// MARK: - Models
struct Item: Identifiable, Decodable, Hashable {
    let Id: String
    let Name: String
    let Overview: String?
    let ProductionYear: Int?
    let `Type`: String?
    var id: String { Id }
}
struct ItemsResponse: Decodable { let Items: [Item] }
struct AuthResponse: Decodable {
    struct U: Decodable { let Id: String }
    let AccessToken: String
    let User: U
}

// MARK: - Jellyfin client
@MainActor
final class Server: ObservableObject {
    @AppStorage("serverURL") var url = ""
    @AppStorage("token") var token = ""
    @AppStorage("userId") var userId = ""
    @Published var recent: [Item] = []
    @Published var movies: [Item] = []
    @Published var shows: [Item] = []
    @Published var error: String?

    var loggedIn: Bool { !token.isEmpty }

    private var auth: String {
        "MediaBrowser Client=\"Flix\", Device=\"iPhone\", DeviceId=\"flix-ios\", Version=\"1.0\""
    }

    // Accepts "192.168.1.20:8096" or full URL
    func normalized(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if !s.hasPrefix("http") { s = "http://" + s }
        if s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func login(address: String, user: String, pass: String) async {
        let base = normalized(address)
        guard let u = URL(string: base + "/Users/AuthenticateByName") else { return }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(auth, forHTTPHeaderField: "X-Emby-Authorization")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["Username": user, "Pw": pass])
        do {
            let (d, _) = try await URLSession.shared.data(for: r)
            let a = try JSONDecoder().decode(AuthResponse.self, from: d)
            url = base; token = a.AccessToken; userId = a.User.Id
            error = nil
            await load()
        } catch { self.error = "Could not connect. Check IP, port and login." }
    }

    func logout() { token = ""; userId = ""; recent = []; movies = []; shows = [] }

    private func fetch(_ query: String) async -> [Item] {
        guard let u = URL(string: "\(url)/Users/\(userId)/Items?Recursive=true&\(query)") else { return [] }
        var r = URLRequest(url: u)
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        let d = try? await URLSession.shared.data(for: r).0
        return d.flatMap { try? JSONDecoder().decode(ItemsResponse.self, from: $0).Items } ?? []
    }

    func load() async {
        recent = await fetch("IncludeItemTypes=Movie,Series&SortBy=DateCreated&SortOrder=Descending&Limit=30")
        movies = await fetch("IncludeItemTypes=Movie&SortBy=SortName&Limit=60")
        shows  = await fetch("IncludeItemTypes=Series&SortBy=SortName&Limit=60")
    }

    func poster(_ id: String) -> URL? { URL(string: "\(url)/Items/\(id)/Images/Primary?maxWidth=400&api_key=\(token)") }
    func backdrop(_ id: String) -> URL? { URL(string: "\(url)/Items/\(id)/Images/Backdrop?maxWidth=1200&api_key=\(token)") }
    func stream(_ id: String) -> URL? {
        URL(string: "\(url)/Videos/\(id)/master.m3u8?MediaSourceId=\(id)&VideoCodec=h264&AudioCodec=aac&SegmentContainer=ts&api_key=\(token)")
    }
}

// MARK: - App
@main
struct FlixApp: App {
    @StateObject var server = Server()
    var body: some Scene {
        WindowGroup {
            Group {
                if server.loggedIn { HomeView() } else { LoginView() }
            }
            .environmentObject(server)
            .preferredColorScheme(.dark)
            .task { if server.loggedIn { await server.load() } }
        }
    }
}

// MARK: - Login (add server by IP)
struct LoginView: View {
    @EnvironmentObject var server: Server
    @State var address = ""
    @State var user = ""
    @State var pass = ""
    @State var busy = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("FLIX").font(.system(size: 48, weight: .heavy)).foregroundColor(.red)
                Text("Connect to your media server").foregroundColor(.gray)
                field("Server IP  e.g. 192.168.1.20:8096", text: $address).keyboardType(.URL)
                field("Username", text: $user)
                SecureField("Password", text: $pass)
                    .padding().background(Color(white: 0.15)).cornerRadius(8)
                if let e = server.error { Text(e).foregroundColor(.red).font(.footnote) }
                Button {
                    busy = true
                    Task { await server.login(address: address, user: user, pass: pass); busy = false }
                } label: {
                    Text(busy ? "Connecting…" : "Connect").bold()
                        .frame(maxWidth: .infinity).padding()
                        .background(Color.red).cornerRadius(8).foregroundColor(.white)
                }
            }.padding(24)
        }
    }
    func field(_ p: String, text: Binding<String>) -> some View {
        TextField(p, text: text)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding().background(Color(white: 0.15)).cornerRadius(8)
    }
}

// MARK: - Home (Netflix style)
struct HomeView: View {
    @EnvironmentObject var server: Server
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let hero = server.recent.first { Hero(item: hero) }
                    Row(title: "Recently Added", items: server.recent)
                    Row(title: "Movies", items: server.movies)
                    Row(title: "TV Shows", items: server.shows)
                }
            }
            .background(Color.black)
            .ignoresSafeArea(edges: .top)
            .navigationDestination(for: Item.self) { DetailView(item: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sign out") { server.logout() }.foregroundColor(.white)
                }
            }
            .refreshable { await server.load() }
        }
    }
}

struct Hero: View {
    @EnvironmentObject var server: Server
    let item: Item
    var body: some View {
        NavigationLink(value: item) {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: server.backdrop(item.Id) ?? server.poster(item.Id)) { $0.resizable().scaledToFill() }
                    placeholder: { Color(white: 0.1) }
                    .frame(height: 460).clipped()
                LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.Name).font(.largeTitle.bold()).foregroundColor(.white)
                    Label("Play", systemImage: "play.fill").bold()
                        .padding(.horizontal, 24).padding(.vertical, 8)
                        .background(Color.white).foregroundColor(.black).cornerRadius(6)
                }.padding()
            }
        }.buttonStyle(.plain)
    }
}

struct Row: View {
    @EnvironmentObject var server: Server
    let title: String
    let items: [Item]
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title3.bold()).foregroundColor(.white).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(items) { i in
                            NavigationLink(value: i) {
                                AsyncImage(url: server.poster(i.Id)) { $0.resizable().scaledToFill() }
                                    placeholder: { Color(white: 0.15) }
                                    .frame(width: 115, height: 170).clipped().cornerRadius(6)
                            }
                        }
                    }.padding(.horizontal)
                }
            }
        }
    }
}

// MARK: - Detail + player
struct DetailView: View {
    @EnvironmentObject var server: Server
    let item: Item
    @State var playing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AsyncImage(url: server.backdrop(item.Id) ?? server.poster(item.Id)) { $0.resizable().scaledToFill() }
                    placeholder: { Color(white: 0.1) }
                    .frame(height: 260).clipped()
                Text(item.Name).font(.title.bold()).padding(.horizontal)
                if let y = item.ProductionYear { Text(String(y)).foregroundColor(.gray).padding(.horizontal) }
                Button { playing = true } label: {
                    Label("Play", systemImage: "play.fill").bold().frame(maxWidth: .infinity).padding()
                        .background(Color.white).foregroundColor(.black).cornerRadius(8)
                }.padding(.horizontal)
                Text(item.Overview ?? "").foregroundColor(.white.opacity(0.8)).padding(.horizontal)
            }
        }
        .background(Color.black)
        .fullScreenCover(isPresented: $playing) {
            if let u = server.stream(item.Id) {
                VideoPlayer(player: AVPlayer(url: u)).ignoresSafeArea()
            }
        }
    }
}
