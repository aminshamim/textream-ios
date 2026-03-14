//
//  PlatformTypes.swift
//  Textream
//
//  Shared platform type aliases for cross-platform support.
//

#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif
