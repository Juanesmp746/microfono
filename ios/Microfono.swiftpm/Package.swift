// swift-tools-version: 5.8
// Proyecto de Swift Playgrounds / Xcode: abre la carpeta Microfono.swiftpm
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "Microfono",
    platforms: [.iOS("16.0")],
    products: [
        .iOSApplication(
            name: "Micrófono",
            targets: ["AppModule"],
            bundleIdentifier: "tech.masimpa.microfono",
            teamIdentifier: "",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .mic),
            accentColor: .presetColor(.red),
            supportedDeviceFamilies: [.phone, .pad],
            supportedInterfaceOrientations: [.portrait],
            capabilities: [
                .microphone(purposeString: "El micrófono capta el sonido y lo reproduce en tu auricular derecho.")
            ],
            // Agrega UIBackgroundModes = audio: sigue sonando con la pantalla bloqueada
            additionalInfoPlistContentFilePath: "AdditionalInfo.plist"
        )
    ],
    targets: [
        .executableTarget(name: "AppModule", path: ".", exclude: ["AdditionalInfo.plist"])
    ]
)
