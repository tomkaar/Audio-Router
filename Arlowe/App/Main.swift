import SwiftUI

/// The process's entry point: runs Arlowe Audio Router, the menu bar app.
@main
enum Main {
    @MainActor
    static func main() {
        ArloweApp.main()
    }
}
