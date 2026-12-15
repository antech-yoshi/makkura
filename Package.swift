// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Makkura",
    platforms: [.macOS(.v14)],
    targets: [
        // 公開されていない IOKit の関数の宣言だけを置く
        .target(name: "CPrivate"),
        .target(name: "MakkuraCore", dependencies: ["CPrivate"]),
        // メニューバーに常駐するアプリ本体
        .executableTarget(name: "Makkura", dependencies: ["MakkuraCore"]),
        // モニターごとの効き方を調べるためのコマンド
        .executableTarget(name: "makkura-probe", dependencies: ["MakkuraCore"]),
        .testTarget(name: "MakkuraCoreTests", dependencies: ["MakkuraCore"]),
    ]
)
