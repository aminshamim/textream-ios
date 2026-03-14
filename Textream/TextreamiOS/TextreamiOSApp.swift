//
//  TextreamiOSApp.swift
//  TextreamiOS
//

import SwiftUI

@main
struct TextreamiOSApp: App {
    @State private var service = iOSTextreamService()

    var body: some Scene {
        WindowGroup {
            iOSContentView()
                .environment(service)
                .onOpenURL { url in
                    service.handleURL(url)
                }
        }
    }
}
