// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "StudioKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "StudioAuth", targets: ["StudioAuth"]),
        // TKL-964: StoreKit 2 purchase with appAccountToken, restore, access from the token. No amplify dependency.
        .library(name: "StudioBilling", targets: ["StudioBilling"]),
    ],
    dependencies: [.package(url: "https://github.com/aws-amplify/amplify-swift", exact: "2.64.0")],
    targets: [
        .target(name: "StudioCore"),
        .target(name: "StudioAuth", dependencies: [
            "StudioCore",
            .product(name: "Amplify", package: "amplify-swift"),
            .product(name: "AWSCognitoAuthPlugin", package: "amplify-swift"),
            .product(name: "AWSPluginsCore", package: "amplify-swift"),
        ]),
        .target(name: "StudioBilling", dependencies: ["StudioCore"]),
        .testTarget(name: "StudioAuthTests", dependencies: [
            "StudioAuth",
            .product(name: "Amplify", package: "amplify-swift"),
            .product(name: "AWSCognitoAuthPlugin", package: "amplify-swift"),
        ]),
        .testTarget(name: "StudioBillingTests", dependencies: ["StudioBilling"]),
    ]
)
