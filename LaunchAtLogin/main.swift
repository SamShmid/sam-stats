//
//  main.swift
//  LaunchAtLogin
//
//  Created by Serhiy Mytrovtsiy on 08/04/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

func main() {
    guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
        exit(1)
    }
    let mainBundleId = bundleIdentifier.replacingOccurrences(of: ".LaunchAtLogin", with: "")
    
    if !NSRunningApplication.runningApplications(withBundleIdentifier: mainBundleId).isEmpty {
        exit(0)
    }
    
    let pathComponents = (Bundle.main.bundlePath as NSString).pathComponents
    guard pathComponents.count >= 5 else {
        exit(1)
    }
    let mainPath = NSString.path(withComponents: Array(pathComponents[0...(pathComponents.count - 5)]))
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    // Sandboxed helpers cannot pass command-line arguments. Forward the login marker.
    let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                       targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                       transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
    configuration.appleEvent = event
    NSWorkspace.shared.openApplication(at: NSURL.fileURL(withPath: mainPath), configuration: configuration, completionHandler: { _, _ in
        exit(0)
    })
}

main()
// Keep the helper alive until Launch Services completes the asynchronous open.
RunLoop.main.run()
