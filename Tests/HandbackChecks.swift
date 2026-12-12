import Foundation
@main enum HandbackChecks {
    static func main() {
        let old = SmartypeConnection(id: 1, physicalID: "P")
        let new = SmartypeConnection(id: 2, physicalID: "P")
        let other = SmartypeConnection(id: 3, physicalID: "X")
        precondition(old.needsCycle([old]))
        precondition(!old.needsCycle([]))
        precondition(!old.needsCycle([new]))
        precondition(!old.needsCycle([other]))
        precondition(!old.needsCycle([other,old]))
        precondition(!old.isRestored([old]))
        precondition(!old.isRestored([other]))
        precondition(!old.isRestored([]))
        precondition(old.isRestored([new]))
        precondition(!old.isRestored([new,old]))
        precondition(!old.isRestored([new,other]))
        print("PASS: only cycle the original connection, verify a new service on the same device")
    }
}
