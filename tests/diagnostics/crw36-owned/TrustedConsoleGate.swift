import CoreFoundation
import CoreGraphics
import Foundation

// Decode only the exported Swift CoreGraphics keys and actual CF value types.
// No alias or heuristic is accepted: an unavailable/malformed field fails.
enum TrustedConsoleGate {
    static func uid(_ object:Any?) -> UInt32? {
        guard let number=object as? NSNumber,CFGetTypeID(number)==CFNumberGetTypeID(),
              Double(number.int64Value)==number.doubleValue else {return nil}
        return UInt32(exactly:number.int64Value)
    }
    static func flag(_ object:Any?) -> Bool? {
        guard let number=object as? NSNumber,CFGetTypeID(number)==CFBooleanGetTypeID() else {return nil}
        return number.boolValue
    }
    static func facts(effective:UInt32,console:UInt32,_ session:[String:Any]?) -> ConsoleFacts? {
        guard let session,
              let uid=uid(session[kCGSessionUserIDKey]),
              let onConsole=flag(session[kCGSessionOnConsoleKey]),
              let loginDone=flag(session[kCGSessionLoginDoneKey]) else {return nil}
        return ConsoleFacts(effective:effective,console:console,session:uid,onConsole:onConsole,loginDone:loginDone)
    }
}
