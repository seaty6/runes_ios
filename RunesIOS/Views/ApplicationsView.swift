import SwiftUI

enum AppRoute: Hashable {
    case score
    case reels
}

// MARK: Applications

struct ApplicationsScreen: View {
    var done: () -> Void = {}
    @ObservedObject private var scores: ScoreStore
    @State private var path: [AppRoute]

    init(scores: ScoreStore? = nil,
         initialPath: [AppRoute] = [], done: @escaping () -> Void = {}) {
        self.scores = scores ?? .shared
        self.done = done
        _path = State(initialValue: initialPath)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                        ForEach(Array(RunesApp.allCases.enumerated()), id: \.element) { index, app in
                            appCard(app).arrive(index)
                        }
                    }
                }
                .padding(Metric.gutter)
            }
            .page()
            .navigationTitle("Applications").navigationBarTitleDisplayMode(.inline)
            .toolbar { BackToolbarItem(action: done) }
            .onAppear { ReelsWeb.warmUp() }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .score: ScoreScreen(store: scores)
                case .reels: ReelsScreen(store: .shared)
                }
            }
        }
        .tint(Color.ink)
        // Over the whole stack, bar included, so the screen blurs as one piece.
        .regularControlsCover(active: showsRunningApp)
    }

    /// Whether the screen in front belongs to an app that is running right now.
    private var showsRunningApp: Bool {
        switch path.last {
        case .score: scores.game.live
        default: false
        }
    }

    private func subtitle(_ app: RunesApp) -> String {
        switch app {
        case .score: return scores.game.live ? scores.game.summary : "Keep score from your band, without looking"
        case .reels: return "Instagram Reels, scrolled from your band"
        }
    }

    private func running(_ app: RunesApp) -> Bool {
        switch app {
        case .score: scores.game.live
        case .reels: false
        }
    }

    /// An app as a card: its icon (orbited while it runs), its name and one line on what
    /// it does or is doing.
    private func appCard(_ app: RunesApp) -> some View {
        NavigationLink(value: app.route) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ZStack {
                        Circle().strokeBorder(Color.rule, lineWidth: Metric.hairline)
                        if running(app) { OrbitDot(radius: 22) }
                        AppIcon(app: app, size: 18)
                    }
                    .frame(width: 44, height: 44)
                    Spacer()
                }
                Text(app.title).font(.heading).padding(.top, 18)
                Text(subtitle(app)).font(.caption).foregroundStyle(Color.muted)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2, reservesSpace: true).padding(.top, 3)
            }
            .padding(Metric.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressRow())
    }
}
