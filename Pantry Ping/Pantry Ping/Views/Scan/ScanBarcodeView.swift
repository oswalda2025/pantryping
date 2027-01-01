//
//  ScanBarcodeView.swift
//  Pantry Ping
//

import AVFoundation
import SwiftData
import SwiftUI
import Vision
import VisionKit

// Scan (or type) a barcode, then:
// - a product you've saved before → Buy Again with its details
// - found in USDA / Open Food Facts → New Product, pre-filled for you to check
// - not found → New Product with the barcode attached, so next time it's recognized
struct ScanBarcodeView: View {
    // Called when a package has been saved, so the presenter can close.
    var onSaved: (GroceryItem) -> Void

    @Query private var products: [Product]
    @State private var usdaKey = USDAKeyStore.shared.read()

    @State private var typedCode = ""
    @FocusState private var isTyping: Bool
    @State private var isLookingUp = false
    @State private var lookupTask: Task<Void, Never>?
    // Where to go once the barcode is resolved. Setting it pushes the next screen.
    @State private var route: Route?
    @State private var message: String?
    // A barcode no database could answer for, offered for adding by hand.
    @State private var unansweredCode: String?
    @State private var camera = CameraState.checking
    // The flashlight, for scanning in a dark cupboard. Only offered while the camera runs.
    @State private var isTorchOn = false
    @State private var scannerLink = ScannerLink()

    // The live scanner needs camera permission. VisionKit reports it as unavailable until
    // access is granted, so the app asks first and then checks again.
    enum CameraState {
        case checking, ready, denied, unavailable
    }

    enum Route: Hashable {
        case buyAgain(Product)
        case newProduct(FoodLookupResult?, barcode: String)
    }

    var body: some View {
        List {
            switch camera {
            case .checking:
                EmptyView()
            case .ready:
                Section {
                    // Paused while another screen is on top, so the camera isn't left running.
                    BarcodeCamera(isActive: route == nil, link: scannerLink) { code in handle(code) }
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .listRowInsets(EdgeInsets())
                        .overlay {
                            if isLookingUp { lookupOverlay }
                        }
                        .overlay(alignment: .topTrailing) {
                            torchButton
                        }
                } footer: {
                    Text("Point the camera at the barcode on the package.")
                }
            case .denied:
                Section {
                    Label("Camera access is off for Pantry Ping, so it can't scan. Type the number under the barcode, or turn the camera on in Settings.",
                          systemImage: "camera.badge.ellipsis")
                        .foregroundStyle(.secondary)
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: settings)
                    }
                }
            case .unavailable:
                Section {
                    Label("This device can't scan barcodes with the camera (for example, the Simulator). Type the number under the barcode instead.",
                          systemImage: "barcode.viewfinder")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                AdaptiveStack {
                    TextField("Barcode number", text: $typedCode)
                        .keyboardType(.numberPad)
                        .focused($isTyping)
                        .accessibilityLabel("Barcode number")
                    Button("Look Up") { handle(typedCode.filter(\.isNumber)) }
                        .disabled(typedCode.filter(\.isNumber).count < 8 || isLookingUp)
                }
                if isLookingUp && camera != .ready {
                    HStack {
                        ProgressView()
                        Text("Looking up…").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Or Type It")
            } footer: {
                Text(FoodLookup.personalKey(usdaKey) == nil
                     ? "Looks it up in Open Food Facts. Sends the barcode, not your name or food list."
                     : "Looks it up in USDA FoodData Central, then Open Food Facts. Sends the barcode, not your name or food list; USDA also gets your key.")
            }

            if let message {
                Section {
                    Text(message).foregroundStyle(Color.warningText)
                    // Keeps the barcode, so the next scan of this food finds it.
                    if let code = unansweredCode {
                        Button("Add by Hand") { route = .newProduct(nil, barcode: code) }
                    }
                }
            }
        }
        .navigationTitle("Scan Barcode")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .navigationDestination(item: $route) { route in
            switch route {
            case .buyAgain(let product):
                BuyAgainView(product: product, afterScan: true, onSaved: onSaved)
            case .newProduct(let lookup, let barcode):
                NewGroceryView(lookup: lookup, barcode: barcode, onSaved: onSaved)
            }
        }
        .onDisappear {
            lookupTask?.cancel()
            setTorch(false)
        }
        // The scanner pauses while the next screen is showing; the light goes off with it.
        .onChange(of: route) { _, newRoute in
            if newRoute != nil { setTorch(false) }
        }
        .task { camera = await Self.checkCamera() }
    }

    // Asks for camera access the first time, then decides what the screen can offer.
    static func checkCamera() async -> CameraState {
        let isSupported = DataScannerViewController.isSupported
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var granted = false
        if isSupported && status == .notDetermined {
            granted = await AVCaptureDevice.requestAccess(for: .video)
        }
        // Read last: the scanner isn't available until access is granted.
        return cameraState(isSupported: isSupported, status: status, granted: granted,
                           isAvailable: DataScannerViewController.isAvailable)
    }

    // `granted` is the answer to the permission question, asked only while `status` is
    // `.notDetermined`. "Camera access is off" is only for access that was refused: sending
    // someone to Settings doesn't help when the scanner itself can't run.
    static func cameraState(isSupported: Bool, status: AVAuthorizationStatus, granted: Bool,
                            isAvailable: Bool) -> CameraState {
        guard isSupported else { return .unavailable }
        switch status {
        case .notDetermined where !granted, .denied, .restricted:
            return .denied
        case .notDetermined, .authorized:
            return isAvailable ? .ready : .unavailable
        @unknown default:
            return .unavailable
        }
    }

    // Shown only when this iPhone has a flashlight; usable only while the camera is scanning.
    @ViewBuilder
    private var torchButton: some View {
        if Torch.isAvailable {
            Button(isTorchOn ? "Turn Off Flashlight" : "Turn On Flashlight",
                   systemImage: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill") {
                setTorch(!isTorchOn)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(isTorchOn ? Color.yellow : Color.white)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.45), in: Circle())
            .padding(10)
            .disabled(route != nil || isLookingUp)
            .accessibilityValue(isTorchOn ? "On" : "Off")
        }
    }

    private func setTorch(_ on: Bool) {
        // Nothing to turn off. (iOS also turns the light off when the scanner stops.)
        guard on || isTorchOn else { return }
        // Only claims "on" when the camera accepted it.
        isTorchOn = Torch.set(on, camera: scannerLink.camera) && on
    }

    private var lookupOverlay: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text("Looking up…")
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // Product barcodes (EAN-8, UPC-E, UPC-A, EAN-13, GTIN-14) are 8, 12, 13, or 14 digits.
    private static let barcodeLengths: Set<Int> = [8, 12, 13, 14]

    private func handle(_ rawCode: String) {
        // Only digits count; anything else (like a lot-number label) isn't a product barcode.
        let trimmed = rawCode.trimmingCharacters(in: .whitespaces)
        guard trimmed.allSatisfy(\.isNumber) else { return }
        let code = trimmed
        guard Self.barcodeLengths.contains(code.count), !isLookingUp, route == nil else {
            if !Self.barcodeLengths.contains(code.count) && !code.isEmpty {
                unansweredCode = nil
                message = "That doesn't look like a product barcode. They have 8, 12, 13, or 14 digits."
            }
            return
        }
        message = nil
        unansweredCode = nil
        // The keyboard would sit over the answer, and taps there wouldn't arrive.
        isTyping = false

        // Already saved? Buying again needs no lookup at all. The exact barcode wins over one
        // that only matches once zeros and short forms are evened out.
        let canonical = FoodLookup.canonical(code)
        if let saved = products.first(where: { $0.barcode == code })
            ?? products.first(where: { $0.barcode.map(FoodLookup.canonical) == canonical }) {
            route = .buyAgain(saved)
            return
        }

        isLookingUp = true
        // A Task runs async work (the network lookup) started from a button or callback.
        lookupTask = Task {
            let outcome = await FoodLookup.lookup(code, usdaKey: usdaKey)
            guard !Task.isCancelled else { return }
            isLookingUp = false
            switch outcome {
            case .found(let result):
                route = .newProduct(result, barcode: code)
            case .notFound:
                route = .newProduct(nil, barcode: code)
            case .offline:
                unansweredCode = code
                message = "Couldn't reach the food databases. Check your connection, or add the item by hand."
            case .unavailable:
                unansweredCode = code
                message = "The food databases can't answer right now. Try again later, or add the item by hand."
            }
        }
    }
}

// Finds the camera the running scanner uses, which differs between iPhones. VisionKit doesn't
// say which one it is, but its preview shows it.
final class ScannerLink {
    weak var scanner: DataScannerViewController?

    // nil until the scanner has started.
    var camera: AVCaptureDevice? {
        guard let layer = scanner?.viewIfLoaded?.layer else { return nil }
        return Self.camera(in: layer)
    }

    static func camera(in layer: CALayer) -> AVCaptureDevice? {
        if let session = (layer as? AVCaptureVideoPreviewLayer)?.session {
            return session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.first { $0.hasTorch }
        }
        for sublayer in layer.sublayers ?? [] {
            if let camera = camera(in: sublayer) { return camera }
        }
        return nil
    }
}

// The camera's flashlight ("torch"). It must be switched on the very camera the scanner is
// using: the light works through the iPhone's other back cameras too, but that takes the
// camera away from the scanner, and its picture freezes.
// Every failure (no torch, no camera, the Simulator, the camera busy) just means "off" —
// it never throws or crashes.
enum Torch {
    // True when there's a flashlight that can be used right now. Only asks, so any back camera will do.
    static var isAvailable: Bool {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return false }
        return camera.hasTorch && camera.isTorchAvailable
    }

    // Turns the light on or off. Returns whether the camera accepted it.
    static func set(_ on: Bool, camera: AVCaptureDevice?) -> Bool {
        guard let camera, camera.hasTorch, camera.isTorchModeSupported(on ? .on : .off) else { return false }
        if on && !camera.isTorchAvailable { return false }   // e.g. overheated
        do {
            try camera.lockForConfiguration()
            defer { camera.unlockForConfiguration() }
            camera.torchMode = on ? .on : .off
            return true
        } catch {
            return false
        }
    }
}

// Apple's live barcode scanner (VisionKit), wrapped for SwiftUI.
// UIViewControllerRepresentable is the bridge that lets a UIKit screen appear in SwiftUI.
struct BarcodeCamera: UIViewControllerRepresentable {
    // Scans only while true (e.g. not while the next screen is showing).
    let isActive: Bool
    let link: ScannerLink
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        // Grocery barcodes only (UPC/EAN), so lot-number or shipping labels aren't picked up.
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        link.scanner = scanner
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        // Keep the coordinator's callback current with this render's closure.
        context.coordinator.onScan = onScan
        if isActive && !scanner.isScanning {
            try? scanner.startScanning()
        } else if !isActive && scanner.isScanning {
            scanner.stopScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan)
    }

    // The scanner reports what it sees through a delegate object.
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String) -> Void
        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let code = barcode.payloadStringValue {
                    onScan(code)
                    return
                }
            }
        }
    }
}
