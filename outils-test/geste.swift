import AppKit
let a = CommandLine.arguments
func point() -> CGPoint { CGPoint(x: Double(a[2])!, y: Double(a[3])!) }
switch a[1] {
case "va": CGWarpMouseCursorPosition(point())
// Comme « va », mais avec un vrai événement de souris : nécessaire pour survoler un bouton.
case "survole":
    for dx in [3.0, 0] {
        let p = CGPoint(x: point().x + dx, y: point().y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(60_000)
    }
case "clic":
    CGWarpMouseCursorPosition(point()); usleep(150_000)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point(), mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(60_000)
    }
case "musique":
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.apple.Music.playerInfo"), object: nil,
        userInfo: ["Player State": a[2], "Name": "Gymnopédie n° 1", "Artist": "Erik Satie"], deliverImmediately: false)
    usleep(200_000)
// Taille de la fenêtre d'Îlot : la même que celle de l'îlot visible.
default:
    let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]
    for w in all where w["kCGWindowOwnerName"] as? String == "Îlot" || w["kCGWindowOwnerName"] as? String == "Ilot" {
        let b = w["kCGWindowBounds"] as! [String: Any]
        if (b["Width"] as! NSNumber).intValue > 100 { print("\(b["Width"]!)x\(b["Height"]!)") }
    }
}
