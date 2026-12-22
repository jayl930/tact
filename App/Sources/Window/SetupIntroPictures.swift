import DesignSystem
import SwiftUI
import TactCore

/// The pictures on the first run's cards: small, still copies of the app, in its language and colors.
/// The people and meetings in them are made up.
enum IntroStage {
    static let size = CGSize(width: 524, height: 340)
}

/// Someone in the pictures.
private struct Someone {
    let name: String
    let color: Int
    private let id = UUID()

    var avatar: AvatarStack.Item { .init(id: id, initial: String(name.prefix(1)), colorIndex: color) }

    @MainActor static var team: [Someone] {
        [
            Someone(name: tr("Mina", "지수"), color: 0),
            Someone(name: tr("Alex", "민준"), color: 1),
            Someone(name: tr("Daniel", "도윤"), color: 2),
            Someone(name: tr("Sora", "서연"), color: 3),
        ]
    }
}

@MainActor private var weekly: String { tr("Weekly sync", "주간 회의") }

/// A window or panel in a picture: an edge and a soft shadow.
private struct Raised: ViewModifier {
    let color: Color
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content
            .background(color, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.popoverEdge))
            .background(shape.fill(color).shadow(color: .black.opacity(0.2), radius: 9, y: 4))
    }
}

private extension View {
    func raised(_ color: Color, radius: CGFloat) -> some View {
        modifier(Raised(color: color, radius: radius))
    }

    /// Text that goes on past the picture fades out, so no line is cut through its letters.
    func fadesOut() -> some View {
        mask(LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 0.97)],
                            startPoint: .top, endPoint: .bottom))
    }
}

// MARK: Recording

/// The menu bar with the popover open, and the shortcut's keys.
struct IntroRecordPicture: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            menuBar
            popover.padding(.top, 32).padding(.trailing, 28)
            VStack(spacing: 10) {
                HStack(spacing: 5) {
                    key("⌥")
                    key("⇧")
                    key("R")
                }
                Text(tr("Works in any app", "어느 앱에서나"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
            }
            .frame(width: IntroStage.size.width - 300 - 28)
            .padding(.top, 152)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var menuBar: some View {
        HStack(spacing: 14) {
            Spacer()
            Image("MenuBarIcon")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 14, height: 14)
                .frame(width: 28, height: 20)
                .background(Palette.control, in: RoundedRectangle(cornerRadius: 5))
            Image(systemName: "magnifyingglass").textRole(.secondary).foregroundStyle(Palette.secondary)
            Text(tr("Tue 22 Dec  10:00", "12월 22일 (화) 10:00")).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(Palette.tile)
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "display").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24)
                Text(tr("1 of 3", "1 / 3")).textRole(.small).foregroundStyle(Palette.secondary)
                Spacer()
                HStack(spacing: 4) {
                    icon("chevron.left")
                    icon("chevron.right").padding(.trailing, 6)
                    icon("plus")
                }
            }
            .padding(.bottom, -6)
            VStack(alignment: .leading, spacing: 6) {
                Text(weekly).font(.system(size: 19, weight: .semibold)).kerning(-0.3).frame(height: 24)
                HStack(spacing: 8) {
                    AvatarStack(Someone.team.map(\.avatar))
                    Text(AppLanguage.people(4)).textRole(.secondary).foregroundStyle(Palette.secondary)
                }
                .frame(height: 24)
            }
            HStack(spacing: 6) {
                tile("person.2", MeetingMode.inPerson.title(.current), count: 3)
                tile("globe", tr("English", "한국어"), count: 2)
                tile("folder", SavePlace.tactName, count: 1)
            }
            MiniWave(scale: 1.25)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Palette.faint, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.outline, lineWidth: 1.5))
            HStack {
                Image(systemName: "square.grid.2x2").font(.system(size: 15)).frame(width: 30, height: 30)
                Spacer()
                Text(TranscriptionTiming.immediately.title).textRole(.secondary).foregroundStyle(Palette.secondary)
                Spacer()
                Image(systemName: "power").font(.system(size: 14)).frame(width: 30, height: 30)
            }
            .padding(.top, -2)
        }
        .padding(Space.standard)
        .frame(width: 300)
        .raised(Palette.background, radius: 14)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .semibold))
            .frame(width: 24, height: 24)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 6))
    }

    private func tile(_ icon: String, _ value: String, count: Int) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(height: 13)
            Text(value).font(.system(size: 13, weight: .medium)).lineLimit(1)
            PositionDots(position: 0, count: count).padding(.top, 2)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
    }

    private func key(_ symbol: String) -> some View {
        Text(symbol)
            .font(.system(size: 14, weight: .medium))
            .frame(width: 30, height: 30)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.popoverEdge))
    }
}

// MARK: Saving

/// A transcript in Tact, and the Markdown files a folder can have as well.
struct IntroSavingPicture: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            column(tr("Always in Tact", "Tact에는 항상")) {
                VStack(alignment: .leading, spacing: Space.standard) {
                    Text(weekly).textRole(.title)
                    IntroLine.first
                    IntroLine.second
                    IntroLine.third
                }
                .padding(.horizontal, 18)
                .padding(.top, Space.standard)
                // As much as the picture shows of the window, which goes on below it.
                .frame(height: IntroStage.size.height - 54, alignment: .top)
                .fadesOut()
                .frame(width: 262, height: 330, alignment: .topLeading)
                .raised(Palette.background, radius: 12)
            }
            column(tr("In a folder, if you want", "폴더에는 원할 때만")) { finder }
        }
        .padding(.top, 24)
        .padding(.horizontal, 20)
    }

    private func column(_ caption: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(caption)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .padding(.leading, 2)
                .frame(height: 30, alignment: .top)
            content()
        }
    }

    private var finder: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                light(1, 0.37, 0.34)
                light(1, 0.74, 0.18)
                light(0.16, 0.78, 0.25)
                Text(tr("Meetings", "회의록")).textRole(.secondary, emphasized: true).padding(.leading, 8)
                Spacer()
            }
            .padding(.horizontal, Space.medium)
            .frame(height: 34)
            Hairline()
            VStack(spacing: 1) {
                file("261222_\(weekly).md", picked: true)
                file(tr("261222_Design review.md", "261222_디자인 리뷰.md"))
                file(tr("261221_Customer call.md", "261221_고객 미팅.md"))
                file(tr("261218_Hiring sync.md", "261218_채용 회의.md"))
            }
            .padding(6)
        }
        .frame(width: 210)
        .raised(Palette.menu, radius: 10)
    }

    private func light(_ red: Double, _ green: Double, _ blue: Double) -> some View {
        Circle().fill(Color(red: red, green: green, blue: blue)).frame(width: 10, height: 10)
    }

    private func file(_ name: String, picked: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(Palette.secondary)
            Text(name).lineLimit(1)
            Spacer(minLength: 0)
        }
        .textRole(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(picked ? Palette.control : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: Voices

/// A transcript with a speaker's menu open on Learn voice.
struct IntroVoicePicture: View {
    /// Drawn at the window's own size, then made to fit.
    private static let scale = 0.847

    var body: some View {
        transcript
            .frame(width: 562, height: 345, alignment: .top)
            .raised(Palette.background, radius: 12)
            .scaleEffect(Self.scale, anchor: .topLeading)
            .padding(.top, 24)
            .padding(.leading, 24)
    }

    private var transcript: some View {
        let team = Someone.team
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.medium) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(weekly).textRole(.title)
                        Spacer()
                        Image(systemName: "ellipsis").textRole(.small).foregroundStyle(Palette.secondary)
                    }
                    HStack(spacing: Space.standard) {
                        HeaderChip(symbol: "calendar", title: weekly)
                        HeaderChip(symbol: "folder", title: SavePlace.tactName, opens: true)
                    }
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                }
                HStack(spacing: 6) {
                    chip(team[0])
                    chip(team[1], open: true)
                        .overlay(alignment: .topLeading) { menu.offset(y: 31) }
                        .zIndex(1)
                    chip(team[3])
                    Spacer()
                    tabs
                }
                .zIndex(1)
            }
            .padding(EdgeInsets(top: 14, leading: 24, bottom: 12, trailing: 24))
            // The open menu hangs over what follows.
            .zIndex(1)
            Hairline()
            VStack(alignment: .leading, spacing: 18) {
                IntroLine.first
                IntroLine.second
                IntroLine.third
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .fadesOut()
        }
    }

    private func chip(_ person: Someone, open: Bool = false) -> some View {
        HStack(spacing: 6) {
            Avatar(initial: person.avatar.initial, color: Palette.person(person.color), size: 16, ring: .clear)
            Text(person.name).textRole(.secondary)
            Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Palette.secondary)
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 24)
        .background(Palette.tile, in: Capsule())
        .overlay(Capsule().inset(by: -1.5).strokeBorder(open ? Palette.outline : .clear, lineWidth: 1.5))
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            Text(tr("Transcript", "대화"))
                .fontWeight(.semibold)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
            Text(tr("Summary", "요약"))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 10)
        }
        .font(.system(size: 12))
        .padding(2)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
    }

    private var menu: some View {
        VStack(spacing: 0) {
            menuRow("pencil", tr("Change person", "다른 사람으로 변경"), more: true)
            menuRow("waveform", tr("Learn voice", "목소리 학습"), hot: true)
        }
        .padding(4)
        .frame(width: 186)
        .raised(Palette.menu, radius: Radius.card)
    }

    private func menuRow(_ icon: String, _ title: String, more: Bool = false, hot: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).textRole(.small).foregroundStyle(Palette.secondary).frame(width: 14)
            Text(title).textRole(.body).lineLimit(1)
            Spacer(minLength: 0)
            if more {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(hot ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Something said, as in a transcript.
private struct IntroLine: View {
    let speaker: Someone
    let time: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Avatar(initial: speaker.avatar.initial, color: Palette.person(speaker.color), size: 26, ring: .clear)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(speaker.name).textRole(.section)
                    Text(time).textRole(.small).foregroundStyle(Palette.secondary)
                }
                Text(text)
                    .textRole(.transcript)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static var first: IntroLine {
        IntroLine(speaker: Someone.team[0], time: "0:03",
                  text: tr("Good morning. Let’s start with the launch plan. Alex, where are we with onboarding?",
                           "좋은 아침입니다. 이번 주 출시 일정부터 볼게요. 민준 님, 온보딩은 어디까지 됐나요?"))
    }

    static var second: IntroLine {
        IntroLine(speaker: Someone.team[1], time: "0:12",
                  text: tr("Onboarding is done. We cut it from five screens to three, and the first test group finished in under a minute.",
                           "온보딩은 끝났습니다. 화면을 다섯 개에서 세 개로 줄였고, 첫 테스트 그룹이 1분 안에 마쳤어요."))
    }

    static var third: IntroLine {
        IntroLine(speaker: Someone.team[3], time: "0:24",
                  text: tr("I heard the same in the interviews. People like that it only asks for permissions when they’re needed.",
                           "인터뷰에서도 비슷한 이야기를 들었어요. 필요할 때만 권한을 묻는 게 좋다고 하더라고요."))
    }
}
