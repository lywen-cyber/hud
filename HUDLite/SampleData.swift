import Foundation

// MARK: - Sample data ONLY.
// These values are invented placeholders for the UI mockup.
// They are NOT the user's real HUD data: no real gold/diamond counts,
// no real message bodies, no real inspiration notes.

// MARK: Today
struct FitnessExercise: Identifiable {
    let id = UUID()
    let name: String
    let unit: String
    let done: Int   // completed cells
    let total = 5
}

struct SampleToday {
    static let gold = 12          // placeholder, not real
    static let diamonds = 58      // placeholder, not real
    static let willFilled = 3     // of 5
    static let exercises: [FitnessExercise] = [
        FitnessExercise(name: "深蹲", unit: "每组 100", done: 2),
        FitnessExercise(name: "推肩", unit: "每组 100", done: 1),
        FitnessExercise(name: "俯卧撑", unit: "每组 50", done: 3),
        FitnessExercise(name: "单臂划船", unit: "每组 50", done: 0),
    ]
    static let boxingDone = false // 空击 5 分钟
    static var doneCount: Int {
        exercises.reduce(0) { $0 + $1.done } + (boxingDone ? 1 : 0)
    }
    static let totalCount = 21

    static let btcPrice = "$90,123"
    static let btcChange = "+2.35%"
    static let btcChangeUp = true
    // Sample sparkline points (0...1), invented
    static let sparkline: [Double] = [
        0.42, 0.38, 0.45, 0.40, 0.48, 0.55, 0.50, 0.58,
        0.54, 0.62, 0.58, 0.66, 0.63, 0.71, 0.68, 0.76,
        0.72, 0.80, 0.77, 0.85,
    ]

    static let missionMain = "示例主线：读完手册第二章"
    static let missionToday = "示例今日主线：写一句今天的复盘"

    static let cognition: [(title: String, tag: String)] = [
        ("示例书目一", "重读"),
        ("示例书目二", "待读"),
        ("示例书目三", "待读"),
    ]
}

// MARK: Inspiration
struct InspirationNote: Identifiable {
    let id = UUID()
    let text: String
    var done: Bool
}

struct SampleInspiration {
    static let xHandle = "@example_user"
    static let xName = "示例账号"
    static let xFollowers = "1,000"   // placeholder
    static let xFollowing = "3,000"   // placeholder
    static let exampleFollowers = "100" // placeholder
    static var totalFollowers: String { "1,100" } // placeholder

    static let notes: [InspirationNote] = [
        InspirationNote(text: "示例灵感：每天先写一句话，再开工。", done: false),
        InspirationNote(text: "示例灵感：复盘只记一条能执行的结论。", done: false),
        InspirationNote(text: "示例灵感：把大目标拆成今天能做的最小一步。", done: true),
        InspirationNote(text: "示例灵感：先做难的那件，再做简单的。", done: false),
    ]
}

// MARK: Messages
enum MessageSource {
    case briefing   // 加密简报 ₿
    case x         // X 动态 𝕏
    case flash     // 财经快讯 ⚡
    case cme       // CME 候选池 📈
}

struct SampleMessage: Identifiable {
    let id = UUID()
    let source: MessageSource
    let title: String
    let time: String   // HH:MM only
    var unread: Bool
}

struct SampleMessages {
    static let today: [SampleMessage] = [
        SampleMessage(source: .briefing, title: "示例：加密市场简报", time: "09:41", unread: true),
        SampleMessage(source: .x, title: "示例：X 关注账号动态", time: "08:15", unread: true),
        SampleMessage(source: .flash, title: "示例：财经快讯", time: "07:50", unread: false),
    ]
    static let yesterday: [SampleMessage] = [
        SampleMessage(source: .cme, title: "示例：CME 候选池更新", time: "22:03", unread: false),
        SampleMessage(source: .briefing, title: "示例：加密市场简报", time: "19:50", unread: false),
        SampleMessage(source: .x, title: "示例：X 关注账号动态", time: "12:30", unread: false),
    ]
    static var unreadCount: Int {
        (today + yesterday).filter { $0.unread }.count
    }
}

// MARK: Wisdom (锦囊) + 7-day fitness history — sample only
struct SampleWisdom {
    // Generic sample quotes, NOT the real HUD wisdom pool
    static let quotes: [(quote: String, source: String)] = [
        ("示例锦囊：先做难的那件，简单的自然会跟上。", "—— 示例"),
        ("示例锦囊：每天进步一点点，复利会替你说话。", "—— 示例"),
        ("示例锦囊：把目标拆到今天能做完的一小步。", "—— 示例"),
    ]
    // Sample history counts (x/21), invented
    static let history: [(day: String, done: Int)] = [
        ("12-15", 18), ("12-16", 21), ("12-17", 12), ("12-18", 21),
        ("12-19", 9), ("12-20", 15), ("12-21", 6),
    ]
}
