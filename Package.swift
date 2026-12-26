// swift-tools-version: 5.9
// 本工程以 LXPlayer.xcodeproj 为准（App 打包/签名/侧载）。
// Package.swift 仅把同一份源码声明为 iOS 库目标，方便用 SwiftPM 工具浏览/索引，
// 不产生可安装的 App。日常开发请打开 LXPlayer.xcodeproj。
import PackageDescription

let package = Package(
    name: "LXPlayer",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(name: "LXPlayer", targets: ["LXPlayer"])
    ],
    targets: [
        .target(
            name: "LXPlayer",
            path: "LXPlayer",
            exclude: [
                "Resources",
                "App"
            ]
        )
    ]
)
