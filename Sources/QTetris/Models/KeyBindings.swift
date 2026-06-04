import Foundation
import AppKit

/// 可绑定的游戏动作。rawValue 作为持久化键（稳定，不随显示文案变化）。
enum GameAction: String, CaseIterable, Codable {
    case moveLeft, moveRight, softDrop, hardDrop, rotateCW, rotateCCW, hold, pause

    /// 设置面板显示用的中文名
    var label: String {
        switch self {
        case .moveLeft:  return "左移"
        case .moveRight: return "右移"
        case .softDrop:  return "软降"
        case .hardDrop:  return "硬降 / 开始"
        case .rotateCW:  return "顺时针旋转"
        case .rotateCCW: return "逆时针旋转"
        case .hold:      return "暂存 (Hold)"
        case .pause:     return "暂停 / 继续"
        }
    }

    /// 设置面板里的展示顺序
    static let ordered: [GameAction] = [
        .moveLeft, .moveRight, .softDrop, .hardDrop, .rotateCW, .rotateCCW, .hold, .pause
    ]
}

/// 自定义按键绑定：每个动作映射到一个 macOS keyCode。
/// 用户可在设置里逐项改键。默认值复刻原先写死的键位。
struct KeyBindings: Codable, Equatable {
    /// 动作 -> keyCode。用 [String:Int] 存储（key=GameAction.rawValue）以便 JSON 持久化。
    var map: [String: Int]

    static let `default` = KeyBindings(map: [
        GameAction.moveLeft.rawValue:  123,  // ←
        GameAction.moveRight.rawValue: 124,  // →
        GameAction.softDrop.rawValue:  125,  // ↓
        GameAction.hardDrop.rawValue:  49,   // 空格
        GameAction.rotateCW.rawValue:  126,  // ↑
        GameAction.rotateCCW.rawValue: 6,    // Z
        GameAction.hold.rawValue:      8,    // C
        GameAction.pause.rawValue:     35,   // P
    ])

    func keyCode(for action: GameAction) -> Int? { map[action.rawValue] }

    mutating func set(_ keyCode: Int, for action: GameAction) {
        // 若该键已绑到别的动作，先解绑（避免一键多义）
        for (k, v) in map where v == keyCode {
            if k != action.rawValue { map.removeValue(forKey: k) }
        }
        map[action.rawValue] = keyCode
    }

    /// keyCode -> 动作 的反查表（KeyCaptureView 用）
    func action(forKeyCode code: Int) -> GameAction? {
        for a in GameAction.allCases where map[a.rawValue] == code { return a }
        return nil
    }

    /// 修饰键（Ctrl/Option/Command/Shift）的 keyCode -> 设备无关类别掩码（NSEvent.ModifierFlags rawValue）。
    /// 这些键只触发 flagsChanged（不触发 keyDown）。用类别掩码判断"按下/松开"，
    /// 对真实硬件和合成事件都成立（设备相关位 0x0008 等仅真实硬件可靠）。
    /// 左右同类键共用一个类别位（如左右 Command 都看 0x100000）——游戏里只绑一个物理键，够用。
    static let modifierMasks: [Int: UInt] = [
        59: 0x40000,  // 左 Control  → .control
        62: 0x40000,  // 右 Control
        56: 0x20000,  // 左 Shift    → .shift
        60: 0x20000,  // 右 Shift
        55: 0x100000, // 左 Command  → .command
        54: 0x100000, // 右 Command
        58: 0x80000,  // 左 Option   → .option
        61: 0x80000,  // 右 Option
    ]

    /// 是否为修饰键 keyCode
    static func isModifier(_ code: Int) -> Bool { modifierMasks[code] != nil }
}

/// macOS keyCode -> 人类可读键名（设置面板显示 / 改键提示）。
enum KeyName {
    static func of(_ code: Int) -> String {
        if let s = table[code] { return s }
        return "键#\(code)"
    }
    static let table: [Int: String] = [
        0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",
        11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",
        18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",
        27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",
        36:"↩",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",
        45:"N",46:"M",47:".",48:"⇥",49:"空格",50:"`",51:"⌫",53:"esc",
        65:".",67:"*",69:"+",75:"/",76:"⌤",78:"-",81:"=",
        82:"0",83:"1",84:"2",85:"3",86:"4",87:"5",88:"6",89:"7",91:"8",92:"9",
        123:"←",124:"→",125:"↓",126:"↑",
        116:"PgUp",121:"PgDn",115:"Home",119:"End",
        // 修饰键（可绑定）
        59:"⌃ Ctrl",62:"⌃ Ctrl(右)",
        56:"⇧ Shift",60:"⇧ Shift(右)",
        55:"⌘ Cmd",54:"⌘ Cmd(右)",
        58:"⌥ Option",61:"⌥ Option(右)",
    ]
}
