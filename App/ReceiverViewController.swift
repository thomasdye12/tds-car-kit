import UIKit
import NetworkExtension
import CoreLocation

final class ReceiverViewController: UIViewController, CLLocationManagerDelegate {
    private let receiver = NativeReceiver()
    private let webDisplay = LocalWebDisplay()
    private let bluetooth = BLEBootstrap()
    private let sameDevice = SameDeviceProbe()
    private let controlBrowser = CarPlayControlBrowser()
    private let receiverBrowser = TDSCarKitReceiverBrowser()
    private let receiverPicker = UIButton(type: .system)
    private let keepAlive = BackgroundKeepAlive()
    private let sessionControl = SessionControl.Listener()
    private let pairingWindow = SessionControl.PairingWindow()
    /// Paused by the user: no automatic start or reconnect until Resume.
    private var paused = false
    private var resumeRequested = false
    /// Stopped by the user: nothing starts or reconnects automatically until they start it again.
    private var userStopped = false
    private let stopButton = UIButton(type: .system)
    private var pairRowView: UIView?
    private var securityRowView: UIView?
    private var retryCount = 0
    private var retryTimer: Timer?
    private var stableTimer: Timer?
    private var lostCheck: DispatchWorkItem?
    /// iPad: iOS handed the main screen to the receiver (TDS icon tapped in CarPlay).
    private var ownedByReceiver = false
    private let securityControl = UISegmentedControl(items: ["WPA2", "WPA3 / WPA2-WPA3"])
    private let allowPairSwitch = UISwitch()
    private let overlayOpacitySlider = UISlider()
    /// Watches the chosen iPad while connected, to reconnect when it restarts.
    private let watchBrowser = TDSCarKitReceiverBrowser()
    private var watchedTargetLost = false
    private let autoSwitch = UISwitch()
    private var autoConnectPending = true
    private var lastAutoAttempt = Date.distantPast
    private let resolutionControl = UISegmentedControl(items: ["960", "1280", "1600", "1920"])
    private let interfaceSizeControl = UISegmentedControl(items: ["Larger", "Standard", "Smaller"])
    private let frameRateControl = UISegmentedControl(items: ["30 fps", "60 fps"])
    private var displayRows: [UIView] = []
    private static let resolutionWidths = [960, 1280, 1600, 1920]
    private static let interfaceWidthsMM = [130, 180, 260]   // Larger, Standard, Smaller
    private var remoteTarget: TDSCarKitReceiverBrowser.Target?
    private let modeControl = UISegmentedControl(items: ["Receive", "This iPhone", "Send to iPad"])
    private var modeCards: [UIButton] = []
    private let roleSection = UIStackView()
    private let roleTitle = UILabel()
    private let wifiWhy = UILabel()
    private var presentedWelcome = false
    private var networkFields: [UIView] = []
    private let nameField = UITextField()
    private let ipField = UITextField()
    private let ssidField = UITextField()
    private let passwordField = UITextField()
    private let channelField = UITextField()
    private let openNetworkSwitch = UISwitch()
    private let audioSwitch = UISwitch()
    private let browserStandbySwitch = UISwitch()
    private var browserRequestedSize: CGSize?
    private let driveControl = UISegmentedControl(items: ["Left-hand drive", "Right-hand drive"])
    private var driveRow: UIView!
    private let networkButton = UIButton(type: .system)
    private let networkSummary = UILabel()
    private let hotspotNote = UILabel()
    private let locationManager = CLLocationManager()
    private var awaitingNetworkPermission = false
    private var fetchingNetwork = false
    private var canDetectWiFiName: Bool { (Bundle.main.object(forInfoDictionaryKey: "TDSWiFiNameDetection") as? String) == "YES" }
    private var settingsStack: UIStackView!
    private var activeTab = 0
    private let tabBar = UIView()
    private var tabButtons: [UIButton] = []
    private let displayScroll = UIScrollView()
    private let setupScroll = UIScrollView()
    private let activityScroll = UIScrollView()
    private var diagnosticsStack: UIStackView!
    private let orientationControl = UISegmentedControl(items: ["Landscape", "Portrait"])
    private var orientationRow: UIView!
    private let bluetoothSetupSwitch = UISwitch()
    private var bluetoothSetupRow: UIView!
    private var needsNetworkDetails: Bool { modeControl.selectedSegmentIndex != 0 || bluetoothSetupSwitch.isOn }
    private let startButton = UIButton(type: .system)
    private let heading = UILabel()
    private let explanation = UILabel()
    private let statusLabel = UILabel()
    private let connectionHelp = UILabel()
    private let webAddress = UILabel()
    private let copyWebAddressButton = UIButton(type: .system)
    private var webURL: String?
    private let logView = UITextView()
    private let videoSurface = H264Surface()
    private let fullscreenButton = UIButton(type: .system)
    private let forgetPasswordButton = UIButton(type: .system)
    private let passwordStatus = UILabel()
    private var contentStack: UIStackView!
    private var videoHeight: NSLayoutConstraint!
    private var fullscreenContainer: UIView?
    private var fullscreenConstraints: [NSLayoutConstraint] = []
    override var prefersStatusBarHidden: Bool { fullscreenContainer != nil }
    override var prefersHomeIndicatorAutoHidden: Bool { fullscreenContainer != nil }
    private var displayedVideo = false
    private var identity: AccessoryIdentity?
    private var running = false {
        didSet {
            // Keep the app alive for as long as a connection exists, so reconnects made
            // in the background survive too.
            if running { keepAlive.start() } else { keepAlive.stop() }
        }
    }
    private var lines: [String] = []
    private var launchedTransportTest = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !running { modeChanged() }
        if !presentedWelcome, !UserDefaults.standard.bool(forKey: "hasSeenWelcomeV2"),
           !ProcessInfo.processInfo.arguments.contains("--test-local-transport") {
            presentedWelcome = true
            showWelcome()
        }
        #if DEBUG
        if !launchedTransportTest, ProcessInfo.processInfo.arguments.contains("--test-local-transport") {
            launchedTransportTest = true
            modeControl.selectedSegmentIndex = 1; modeChanged(); toggleReceiver()
        }
        #endif
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "TDS Car Kit"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "questionmark.circle"), style: .plain,
                                                           target: self, action: #selector(showWelcome))
        navigationItem.leftBarButtonItem?.accessibilityLabel = "How TDS Car Kit works"
        locationManager.delegate = self
        heading.font = .preferredFont(forTextStyle: .largeTitle)
        heading.numberOfLines = 0

        explanation.font = .preferredFont(forTextStyle: .body); explanation.textColor = .secondaryLabel; explanation.numberOfLines = 0
        [heading, explanation, statusLabel, connectionHelp, networkSummary].forEach { $0.adjustsFontForContentSizeCategory = true; $0.lineBreakMode = .byWordWrapping }
        statusLabel.font = .preferredFont(forTextStyle: .headline); statusLabel.numberOfLines = 0
        nameField.text = UserDefaults.standard.string(forKey: "receiverName") ?? "TDS Car Kit"
        ipField.text = ReceiverConfiguration.localIPv4Addresses().first
        ssidField.text = UserDefaults.standard.string(forKey: "wifiSSID")
        ssidField.addTarget(self, action: #selector(networkNameChanged), for: .editingChanged)
        ssidField.addTarget(self, action: #selector(loadWiFiPassword), for: .editingDidEnd)
        channelField.text = String(UserDefaults.standard.object(forKey: "wifiChannel") as? Int ?? 36)
        networkFields = [field(nameField, title: "Receiver name"), field(ipField, title: "This device’s Wi-Fi IP address"),
            field(ssidField, title: "Connected Wi-Fi network name"), field(passwordField, title: "Wi-Fi password")]
        let openLabel = UILabel(); openLabel.text = "Open network (no password)"; openLabel.font = .preferredFont(forTextStyle: .footnote)
        let openRow = UIStackView(arrangedSubviews: [openLabel, openNetworkSwitch]); openRow.spacing = 12
        networkFields.append(openRow)
        audioSwitch.isOn = UserDefaults.standard.object(forKey: "speakerAudio") as? Bool ?? true
        let audioLabel = UILabel(); audioLabel.text = "Play audio on this device"; audioLabel.font = .preferredFont(forTextStyle: .footnote)
        let audioRow = UIStackView(arrangedSubviews: [audioLabel, audioSwitch]); audioRow.spacing = 12
        networkFields.append(audioRow)
        browserStandbySwitch.isOn = UserDefaults.standard.bool(forKey: "browserStandby")
        browserStandbySwitch.addTarget(self, action: #selector(browserStandbyChanged), for: .valueChanged)
        let standbyLabel = UILabel(); standbyLabel.text = "Keep browser link ready while app is open"
        standbyLabel.font = .preferredFont(forTextStyle: .footnote); standbyLabel.numberOfLines = 0
        let standbyRow = UIStackView(arrangedSubviews: [standbyLabel, browserStandbySwitch]); standbyRow.spacing = 12
        let standbyHelp = UILabel(); standbyHelp.text = "Open the link in your car browser, then tap Connect CarPlay there. The browser chooses the display size before CarPlay starts."
        standbyHelp.font = .preferredFont(forTextStyle: .footnote); standbyHelp.textColor = .secondaryLabel; standbyHelp.numberOfLines = 0
        let browserStandbySection = UIStackView(arrangedSubviews: [standbyRow, standbyHelp])
        browserStandbySection.axis = .vertical; browserStandbySection.spacing = 8
        let bluetoothLabel = UILabel(); bluetoothLabel.text = "Bluetooth setup (experimental)"; bluetoothLabel.font = .preferredFont(forTextStyle: .footnote)
        bluetoothSetupSwitch.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        bluetoothSetupRow = UIStackView(arrangedSubviews: [bluetoothLabel, bluetoothSetupSwitch])
        (bluetoothSetupRow as? UIStackView)?.spacing = 12
        let storedMode = UserDefaults.standard.object(forKey: "connectionMode") as? Int ?? 2
        modeControl.selectedSegmentIndex = UIDevice.current.userInterfaceIdiom == .phone ? min(2, max(0, storedMode)) : 0
        modeControl.isHidden = true
        modeControl.setEnabled(UIDevice.current.userInterfaceIdiom == .phone, forSegmentAt: 1)
        modeControl.setEnabled(UIDevice.current.userInterfaceIdiom == .phone, forSegmentAt: 2)
        if UIDevice.current.userInterfaceIdiom == .phone, UserDefaults.standard.bool(forKey: "sendToReceiver") {
            modeControl.selectedSegmentIndex = 2
        }
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        connectionHelp.font = .preferredFont(forTextStyle: .body)
        connectionHelp.textColor = .secondaryLabel; connectionHelp.numberOfLines = 0
        webAddress.font = .preferredFont(forTextStyle: .footnote)
        webAddress.textColor = .secondaryLabel; webAddress.numberOfLines = 0
        webAddress.isHidden = true
        copyWebAddressButton.setTitle("Copy browser link", for: .normal)
        copyWebAddressButton.addTarget(self, action: #selector(copyWebAddress), for: .touchUpInside)
        copyWebAddressButton.isHidden = true
        receiverPicker.configuration = .bordered(); receiverPicker.showsMenuAsPrimaryAction = true
        let stack = UIStackView(arrangedSubviews: [heading, explanation, statusLabel, connectionHelp, webAddress, copyWebAddressButton, receiverPicker])
        roleTitle.text = "Choose where CarPlay appears"
        roleTitle.font = .preferredFont(forTextStyle: .headline)
        roleTitle.adjustsFontForContentSizeCategory = true
        roleSection.axis = .vertical; roleSection.spacing = 10
        roleSection.addArrangedSubview(roleTitle)
        let choices: [(String, String, String)] = [
            ("Display on this iPhone", "CarPlay stays on this phone. Share it with a car browser if you want a larger screen.", "iphone"),
            ("Send to an iPad", "This phone sends CarPlay to an iPad running TDS Car Kit.", "ipad"),
            ("Receive on this iPhone", "Use this iPhone as the screen for another iPhone.", "rectangle.on.rectangle")
        ]
        for (index, item) in [(1, choices[0]), (2, choices[1]), (0, choices[2])] {
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.title = item.0; config.subtitle = item.1
            config.image = UIImage(systemName: item.2)
            config.imagePlacement = .leading; config.imagePadding = 14
            config.titleAlignment = .leading
            config.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
            button.configuration = config
            button.contentHorizontalAlignment = .leading
            button.layer.cornerRadius = 16
            button.layer.borderWidth = 1.5
            button.tag = index
            button.addTarget(self, action: #selector(selectMode(_:)), for: .touchUpInside)
            button.accessibilityLabel = "\(item.0). \(item.1)"
            roleSection.addArrangedSubview(button)
            modeCards.append(button)
        }
        let ipadRole = UILabel()
        ipadRole.text = "This iPad is a CarPlay display. Start the display here, then connect from TDS Car Kit on your iPhone."
        ipadRole.numberOfLines = 0
        ipadRole.font = .preferredFont(forTextStyle: .body)
        ipadRole.textColor = .secondaryLabel
        ipadRole.adjustsFontForContentSizeCategory = true
        roleSection.addArrangedSubview(ipadRole)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        ipadRole.isHidden = !isPad
        roleTitle.text = isPad ? "Ready to receive on this iPad" : "Choose where CarPlay appears"
        modeCards.forEach { $0.isHidden = isPad }
        stack.insertArrangedSubview(roleSection, at: 0)
        settingsStack = UIStackView(arrangedSubviews: [bluetoothSetupRow!] + networkFields)
        settingsStack.axis = .vertical; settingsStack.spacing = 16
        settingsStack.isLayoutMarginsRelativeArrangement = true
        settingsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 20, leading: 16, bottom: 20, trailing: 16)
        settingsStack.backgroundColor = .secondarySystemGroupedBackground; settingsStack.layer.cornerRadius = 20
        if !isPad { settingsStack.addArrangedSubview(browserStandbySection) }
        driveControl.selectedSegmentIndex = (UserDefaults.standard.object(forKey: "rightHandDrive") as? Bool ?? true) ? 1 : 0
        driveControl.addTarget(self, action: #selector(driveChanged), for: .valueChanged)
        let driveLabel = UILabel(); driveLabel.text = "Driver’s seat"
        let driveStack = UIStackView(arrangedSubviews: [driveLabel, driveControl]); driveStack.axis = .vertical; driveStack.spacing = 8
        driveRow = driveStack; settingsStack.insertArrangedSubview(driveStack, at: 1)
        networkButton.setTitle("Detect current Wi-Fi", for: .normal)
        networkButton.addTarget(self, action: #selector(detectNetwork), for: .touchUpInside)
        settingsStack.insertArrangedSubview(networkButton, at: 2)
        networkSummary.font = .preferredFont(forTextStyle: .footnote); networkSummary.textColor = .secondaryLabel; networkSummary.numberOfLines = 0
        stack.addArrangedSubview(networkSummary)
        hotspotNote.font = .preferredFont(forTextStyle: .footnote); hotspotNote.textColor = .secondaryLabel; hotspotNote.numberOfLines = 0
        hotspotNote.text = "For iPhone hotspot: enable Personal Hotspot in Settings and connect the iPad to it. Keep a Wi-Fi profile saved here for the CarPlay handshake. Hotspot passwords are managed by iOS."
        settingsStack.addArrangedSubview(hotspotNote)
        autoSwitch.isOn = UserDefaults.standard.object(forKey: "autoConnect") as? Bool ?? true
        autoSwitch.addTarget(self, action: #selector(autoChanged), for: .valueChanged)
        let autoLabel = UILabel(); autoLabel.numberOfLines = 0; autoLabel.font = .preferredFont(forTextStyle: .footnote)
        autoLabel.text = isPad ? "Start the display automatically when the app opens" : "Connect to the iPad automatically"
        let autoRow = UIStackView(arrangedSubviews: [autoLabel, autoSwitch]); autoRow.spacing = 12
        settingsStack.insertArrangedSubview(autoRow, at: 1)
        if isPad {
            allowPairSwitch.isOn = false   // never persisted: opt in each time
            let pairLabel = UILabel(); pairLabel.numberOfLines = 0; pairLabel.font = .preferredFont(forTextStyle: .footnote)
            pairLabel.text = "Allow any device to pair (only if your iPhone is refused)"
            let pairRow = UIStackView(arrangedSubviews: [pairLabel, allowPairSwitch]); pairRow.spacing = 12; pairRowView = pairRow
            settingsStack.insertArrangedSubview(pairRow, at: 2)
        } else {
            securityControl.selectedSegmentIndex = (UserDefaults.standard.object(forKey: "wifiSecurityType") as? Int ?? 3) == 2 ? 0 : 1
            securityControl.addTarget(self, action: #selector(securityChanged), for: .valueChanged)
            let secLabel = UILabel(); secLabel.text = "Wi-Fi security"
            let secNote = UILabel(); secNote.numberOfLines = 0; secNote.font = .preferredFont(forTextStyle: .footnote); secNote.textColor = .secondaryLabel
            secNote.text = "Match your router. Choose WPA3 unless your network is WPA2-only."
            let secRow = UIStackView(arrangedSubviews: [secLabel, securityControl, secNote]); secRow.axis = .vertical; secRow.spacing = 8; securityRowView = secRow
            networkFields.append(secRow); settingsStack.addArrangedSubview(secRow)
        }
        if isPad {
            let defaults = UserDefaults.standard
            resolutionControl.selectedSegmentIndex = Self.resolutionWidths.firstIndex(of: defaults.object(forKey: "displayWidth") as? Int ?? 1280) ?? 1
            interfaceSizeControl.selectedSegmentIndex = Self.interfaceWidthsMM.firstIndex(of: defaults.object(forKey: "displayPhysicalMM") as? Int ?? 180) ?? 1
            frameRateControl.selectedSegmentIndex = (defaults.object(forKey: "displayFPS") as? Int ?? 30) == 60 ? 1 : 0
            [resolutionControl, interfaceSizeControl, frameRateControl].forEach { $0.addTarget(self, action: #selector(displaySettingsChanged), for: .valueChanged) }
            func row(_ title: String, _ control: UIView, _ note: String) -> UIView {
                let label = UILabel(); label.text = title
                let detail = UILabel(); detail.text = note; detail.numberOfLines = 0
                detail.font = .preferredFont(forTextStyle: .footnote); detail.textColor = .secondaryLabel
                let stack = UIStackView(arrangedSubviews: [label, control, detail]); stack.axis = .vertical; stack.spacing = 8
                return stack
            }
            displayRows = [
                row("Resolution (pixels wide)", resolutionControl, "Higher is sharper; lower is smoother on older iPads."),
                row("Interface size", interfaceSizeControl, "How big CarPlay icons and text appear."),
                row("Frame rate", frameRateControl, "60 fps is smoother but uses more battery and Wi-Fi. Changes apply the next time the display starts."),
                row("Settings button visibility", overlayOpacitySlider, "How visible the gear over CarPlay is (bottom corner, opposite the dock). Tap it for Pause and Settings. The TDS Car Kit icon on the CarPlay Home Screen does the same.")]
            overlayOpacitySlider.minimumValue = 0.05; overlayOpacitySlider.maximumValue = 1
            overlayOpacitySlider.value = defaults.object(forKey: "overlayOpacity") as? Float ?? 0.5
            overlayOpacitySlider.addTarget(self, action: #selector(overlayOpacityChanged), for: .valueChanged)
            for (offset, item) in displayRows.enumerated() { settingsStack.insertArrangedSubview(item, at: 3 + offset) }
        }
        contentStack = stack
        orientationControl.selectedSegmentIndex = UserDefaults.standard.bool(forKey: "portraitDisplay") ? 1 : 0
        orientationControl.addTarget(self, action: #selector(orientationChanged), for: .valueChanged)
        let orientationLabel = UILabel(); orientationLabel.text = "CarPlay orientation"
        let orientationNote = UILabel(); orientationNote.text = "Choose before connecting. Stop and reconnect to change the CarPlay layout."; orientationNote.numberOfLines = 0
        orientationNote.font = .preferredFont(forTextStyle: .footnote); orientationNote.textColor = .secondaryLabel
        let orientationStack = UIStackView(arrangedSubviews: [orientationLabel, orientationControl, orientationNote])
        orientationStack.axis = .vertical; orientationStack.spacing = 8
        orientationRow = orientationStack; settingsStack.insertArrangedSubview(orientationStack, at: 2)
        passwordField.isSecureTextEntry = true
        ipField.keyboardType = .decimalPad
        wifiWhy.numberOfLines = 0
        wifiWhy.font = .preferredFont(forTextStyle: .subheadline)
        wifiWhy.adjustsFontForContentSizeCategory = true
        wifiWhy.textColor = .secondaryLabel
        wifiWhy.text = "Why these Wi-Fi details? During CarPlay setup, this app gives iOS the network name and password for the connection. It does not join or create the network for you. The password stays in this device’s Keychain and can be removed below."
        settingsStack.insertArrangedSubview(wifiWhy, at: 0)
        passwordStatus.font = .preferredFont(forTextStyle: .footnote); passwordStatus.numberOfLines = 0
        passwordStatus.textColor = .secondaryLabel
        forgetPasswordButton.setTitle("Forget saved Wi-Fi password", for: .normal)
        forgetPasswordButton.addTarget(self, action: #selector(forgetWiFiPassword), for: .touchUpInside)
        settingsStack.addArrangedSubview(passwordStatus); settingsStack.addArrangedSubview(forgetPasswordButton)
        // Group the Setup screen by importance: switches first, then display, then Wi-Fi.
        func header(_ text: String) -> UILabel {
            let label = UILabel(); label.text = text.uppercased()
            label.font = .preferredFont(forTextStyle: .footnote).withSize(13); label.textColor = .secondaryLabel
            return label
        }
        func divider() -> UIView {
            let line = UIView(); line.backgroundColor = .separator
            line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
            return line
        }
        var ordered: [UIView] = [header("Automatic & connection"), autoRow, networkFields[5]]   // auto start/connect, audio
        if let pairRowView { ordered.append(pairRowView) }
        ordered.append(bluetoothSetupRow)
        if !isPad { ordered.append(browserStandbySection) }
        ordered.append(networkFields[4])                                                        // open network
        ordered += [divider(), header("Display"), orientationRow, driveRow] + displayRows
        ordered += [divider(), header("Wi-Fi network"), wifiWhy, networkButton] + Array(networkFields[0...3])
        if let securityRowView { ordered.append(securityRowView) }
        ordered += [passwordStatus, forgetPasswordButton, hotspotNote]
        settingsStack.arrangedSubviews.forEach { settingsStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        ordered.forEach { settingsStack.addArrangedSubview($0) }
        startButton.configuration = .filled(); startButton.setTitle("Start receiver", for: .normal)
        startButton.addTarget(self, action: #selector(toggleReceiver), for: .touchUpInside)
        startButton.configuration?.cornerStyle = .large
        startButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24)
        stack.addArrangedSubview(startButton)
        stopButton.configuration = .bordered(); stopButton.configuration?.cornerStyle = .large
        stopButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 24)
        stopButton.setTitle("Stop", for: .normal); stopButton.tintColor = .systemRed
        stopButton.addTarget(self, action: #selector(stopEverything), for: .touchUpInside)
        stopButton.isHidden = true
        stack.addArrangedSubview(stopButton)
        videoSurface.isHidden = true
        videoHeight = videoSurface.heightAnchor.constraint(equalTo: videoSurface.widthAnchor, multiplier: displayAspectHeight)
        videoHeight.priority = .defaultLow
        videoHeight.isActive = true
        stack.addArrangedSubview(videoSurface)
        fullscreenButton.setTitle("Show CarPlay full screen", for: .normal)
        fullscreenButton.addTarget(self, action: #selector(showFullscreen), for: .touchUpInside)
        fullscreenButton.isHidden = true; stack.addArrangedSubview(fullscreenButton)
        logView.isEditable = false; logView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        logView.backgroundColor = .secondarySystemBackground; logView.layer.cornerRadius = 12
        logView.heightAnchor.constraint(greaterThanOrEqualToConstant: 420).isActive = true
        let copyButton = UIButton(type: .system); copyButton.setTitle("Copy log", for: .normal)
        copyButton.addTarget(self, action: #selector(copyLog), for: .touchUpInside)
        diagnosticsStack = UIStackView(arrangedSubviews: [logView, copyButton]); diagnosticsStack.axis = .vertical; diagnosticsStack.spacing = 8
        stack.axis = .vertical; stack.spacing = 16
        let setupTitle = UILabel(); setupTitle.text = "Connection setup"; setupTitle.font = .preferredFont(forTextStyle: .largeTitle)
        setupTitle.adjustsFontForContentSizeCategory = true
        let setupIntro = UILabel(); setupIntro.text = "These settings apply to the role selected on the Display tab."
        setupIntro.font = .preferredFont(forTextStyle: .body); setupIntro.textColor = .secondaryLabel; setupIntro.numberOfLines = 0
        let setupContent = UIStackView(arrangedSubviews: [setupTitle, setupIntro, settingsStack])
        setupContent.axis = .vertical; setupContent.spacing = 16
        let activityTitle = UILabel(); activityTitle.text = "Connection activity"; activityTitle.font = .preferredFont(forTextStyle: .largeTitle)
        activityTitle.adjustsFontForContentSizeCategory = true
        let activityIntro = UILabel(); activityIntro.text = "Connection events and diagnostics appear here. Copy the log if you need help troubleshooting."
        activityIntro.font = .preferredFont(forTextStyle: .body); activityIntro.textColor = .secondaryLabel; activityIntro.numberOfLines = 0
        let activityContent = UIStackView(arrangedSubviews: [activityTitle, activityIntro, diagnosticsStack])
        activityContent.axis = .vertical; activityContent.spacing = 16
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBar.backgroundColor = .secondarySystemGroupedBackground
        view.addSubview(tabBar)
        let tabItems = [("Display", "car.side"), ("Setup", "slider.horizontal.3"), ("Activity", "waveform.path")]
        let tabStack = UIStackView()
        tabStack.axis = .horizontal; tabStack.distribution = .fillEqually; tabStack.spacing = 8
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(tabStack)
        for (index, item) in tabItems.enumerated() {
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.title = item.0; config.image = UIImage(systemName: item.1)
            config.imagePlacement = .top; config.imagePadding = 3
            config.titleAlignment = .center
            config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
            button.configuration = config
            button.tag = index
            button.layer.cornerRadius = 14
            button.addTarget(self, action: #selector(selectTabButton(_:)), for: .touchUpInside)
            button.accessibilityLabel = item.0
            tabStack.addArrangedSubview(button)
            tabButtons.append(button)
        }
        for (scroll, content) in [(displayScroll, stack), (setupScroll, setupContent), (activityScroll, activityContent)] {
            scroll.translatesAutoresizingMaskIntoConstraints = false
            content.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scroll); scroll.addSubview(content)
            let width = content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
            width.priority = UILayoutPriority(999)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: tabBar.topAnchor),
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
                content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
                content.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
                width,
                content.widthAnchor.constraint(lessThanOrEqualToConstant: 720)
            ])
        }
        NSLayoutConstraint.activate([
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tabStack.topAnchor.constraint(equalTo: tabBar.topAnchor, constant: 8),
            tabStack.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor, constant: 20),
            tabStack.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor, constant: -20),
            tabStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4)
        ])
        let keyboardBar = UIToolbar()
        keyboardBar.items = [UIBarButtonItem(systemItem: .flexibleSpace),
                             UIBarButtonItem(title: "Done", style: .done, target: self, action: #selector(dismissKeyboard))]
        keyboardBar.sizeToFit()
        for input in [nameField, ipField, ssidField, passwordField] {
            input.inputAccessoryView = keyboardBar
            input.returnKeyType = .done
            input.addTarget(self, action: #selector(dismissKeyboard), for: .editingDidEndOnExit)
        }
        [displayScroll, setupScroll, activityScroll].forEach { $0.keyboardDismissMode = .interactive }
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        dismissTap.cancelsTouchesInView = false
        setupScroll.addGestureRecognizer(dismissTap)
        selectTab(0)
        receiver.onLog = { [weak self] in self?.log($0) }; bluetooth.onLog = { [weak self] in self?.log($0) }
        receiver.onControlConnected = { [weak self] in self?.sameDevice.didConnectControl() }
        receiver.onVideo = { [weak self] data in
            guard let self, self.running else { return }
            // The display layer cannot render in the background; skip until we return
            // (foregrounded() asks for a fresh frame).
            guard UIApplication.shared.applicationState != .background else { return }
            self.webDisplay.receiveVideo(data)
            do {
                try self.videoSurface.enqueue(accessUnit: data)
                self.videoSurface.isHidden = false
                if !self.displayedVideo {
                    self.displayedVideo = true; self.statusLabel.text = "Receiving CarPlay video"
                    self.fullscreenButton.isHidden = false
                    self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Back to CarPlay", style: .done,
                        target: self, action: #selector(self.backToCarPlay))
                    self.log("Video data delivered to the native display layer")
                    // Insurance against a corrupt first picture: ask for clean frames as video starts.
                    for delay in [0.5, 2.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.receiver.requestKeyFrame() }
                    }
                    if UIDevice.current.userInterfaceIdiom == .pad { self.showFullscreen() }
                }
            } catch { self.log("Video display error: \(error)") }
        }
        videoSurface.onLog = { [weak self] in self?.log($0) }
        videoSurface.onNeedsKeyframe = { [weak self] in self?.receiver.requestKeyFrame() }
        receiver.onPCM = { [weak self] in self?.webDisplay.receiveAudio($0) }
        webDisplay.onTouch = { [weak self] x, y, down in self?.receiver.touch(x: x, y: y, down: down) }
        webDisplay.onLog = { [weak self] in self?.log($0) }
        webDisplay.onReady = { [weak self] port in
            guard let self else { return }
            guard let address = ReceiverConfiguration.personalHotspotAddress() ?? ReceiverConfiguration.localIPv4Addresses().first else {
                self.webAddress.text = "Connect this iPhone to Wi-Fi or enable Personal Hotspot to get a browser link."
                self.webAddress.isHidden = false; self.copyWebAddressButton.isHidden = true; return
            }
            self.webURL = "http://\(address):\(port)/?pin=\(self.webDisplay.pin)"
            self.webAddress.text = "Browser link: \(self.webURL!)\nOpen on the same Wi-Fi, then tap Connect CarPlay in the browser."
            self.webAddress.isHidden = false
            self.copyWebAddressButton.isHidden = false
        }
        webDisplay.onPINChanged = { [weak self] in
            DispatchQueue.main.async {
                guard let self, let url = self.webURL, let range = url.range(of: "?pin=") else { return }
                self.webURL = String(url[..<range.upperBound]) + self.webDisplay.pin
                self.webAddress.text = "Browser link: \(self.webURL!)\nOpen on the same Wi-Fi, then tap Connect CarPlay in the browser."
                self.log("Browser code changed after repeated wrong attempts")
            }
        }
        webDisplay.onConnect = { [weak self] size in
            guard let self else { return }
            guard !self.running else {
                self.webDisplay.setReceiverState("busy", message: "Stop the current connection in the iPhone app first.")
                return
            }
            self.browserRequestedSize = size
            self.log("Browser requested CarPlay viewport \(Int(size.width))×\(Int(size.height))")
            self.modeControl.selectedSegmentIndex = 1
            self.modeChanged()
            self.toggleReceiver()
            if !self.running {
                self.browserRequestedSize = nil
                self.webDisplay.setReceiverState("ready", message: self.statusLabel.text ?? "Check Setup on the iPhone.")
            }
        }
        videoSurface.onTouch = { [weak self] point, down in
            self?.receiver.touch(x: UInt16(clamping: Int(point.x)), y: UInt16(clamping: Int(point.y)), down: down)
        }
        receiver.onFailure = { [weak self] in self?.stop() }
        receiver.onPairingRefused = { [weak self] in
            self?.statusLabel.text = "Blocked a pairing attempt from a device that is not using TDS Car Kit."
        }
        receiver.onPeerChanged = { [weak self] peer in self?.sessionControl.allowedPeer = peer }
        receiver.onSessionsEnded = { [weak self] in
            guard let self, self.running, self.displayedVideo else { return }
            self.log("CarPlay session closed")
            self.ownedByReceiver = false
            self.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, !self.running, !self.paused, !self.userStopped, self.autoSwitch.isOn, self.identity != nil else { return }
                self.toggleReceiver()
            }
        }
        receiver.onScreenOwnedByReceiver = { [weak self] owned in
            guard let self else { return }
            self.ownedByReceiver = owned
            self.log(owned ? "TDS Car Kit icon tapped in CarPlay" : "CarPlay took the screen back")
            if owned { self.showCarKitPanel() } else { self.hideCarKitPanel() }
        }
        bluetooth.onFailure = { [weak self] message in
            self?.stop()
            self?.statusLabel.text = message
        }
        bluetooth.onAdvertising = { [weak self] in
            guard let self, self.running else { return }
            self.statusLabel.text = "Bluetooth advertising · waiting for iPhone"
        }
        controlBrowser.onLog = { [weak self] in self?.log($0) }
        receiverBrowser.onLog = { [weak self] in self?.log($0) }
        receiverBrowser.onTargets = { [weak self] targets in
            guard let self, !self.running, self.modeControl.selectedSegmentIndex == 2 else { return }
            if let selected = self.remoteTarget, !targets.contains(selected) { self.remoteTarget = nil }
            self.receiverPicker.isEnabled = !targets.isEmpty
            self.receiverPicker.setTitle(self.remoteTarget.map { "\($0.name) · \($0.address)" }
                ?? (targets.isEmpty ? "Searching for iPad receivers…" : "Choose iPad receiver"), for: .normal)
            self.receiverPicker.menu = UIMenu(children: targets.map { target in
                UIAction(title: target.name, subtitle: "\(target.address):\(target.port)") { [weak self] _ in
                    self?.remoteTarget = target
                    self?.receiverPicker.setTitle("\(target.name) · \(target.address)", for: .normal)
                }
            })
            self.autoConnectIfPossible(targets)
        }
        sameDevice.onStage = { [weak self] message in
            guard let self else { return }
            if self.modeControl.selectedSegmentIndex == 2 {
                self.statusLabel.text = message.contains("requested")
                    ? "Connection requested · keep this app open" : "Connecting to your iPad…"
            } else { self.statusLabel.text = "Connecting CarPlay…" }
        }
        sameDevice.onLog = { [weak self] in self?.log($0) }
        sameDevice.onFinished = { [weak self] message in
            guard let self else { return }
            self.stop()
            self.statusLabel.text = message
            if message.contains("rejected") { self.log("Not retrying: iOS rejected the accessory"); return }
            self.scheduleRetry("Connection ended")
        }
        loadIdentity()
        loadWiFiPassword()
        modeChanged()
        if browserStandbySwitch.isOn { webDisplay.start() }
        #if targetEnvironment(macCatalyst)
        log("Running the native UIKit target on Mac Catalyst; no external receiver process")
        #elseif targetEnvironment(simulator)
        log("Simulator: Bluetooth hardware connections are not validated here")
        #else
        log("Running native iPad/iPhone target")
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(foregrounded), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(backgrounded), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleCommand(_:)), name: CarKitCommands.notification, object: nil)
        keepAlive.onLog = { [weak self] in self?.log($0) }
        if UIDevice.current.userInterfaceIdiom == .pad {
            sessionControl.onLog = { [weak self] in self?.log($0) }
            sessionControl.onEndSession = { [weak self] in self?.remoteEndedSession() }
            receiver.pairingWindow = pairingWindow
            sessionControl.onHello = { [weak self] host in self?.pairingWindow.open(for: host) }
            sessionControl.start()
        }
        watchBrowser.onTargets = { [weak self] targets in self?.watchedTargetsChanged(targets) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            if let command = CarKitCommands.pending { CarKitCommands.pending = nil; self.perform(command) }
            else { self.autoStartReceiverIfNeeded() }
        }
    }
    private func field(_ input: UITextField, title: String) -> UIView {
        let label = UILabel(); label.text = title; label.font = .preferredFont(forTextStyle: .caption1)
        input.borderStyle = .roundedRect; input.autocorrectionType = .no; input.autocapitalizationType = .none
        let stack = UIStackView(arrangedSubviews: [label, input]); stack.axis = .vertical; stack.spacing = 5
        return stack
    }
    private var displayAspectHeight: CGFloat {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return 720.0 / 1280.0 }
        let size = view.window?.windowScene?.screen.bounds.size ?? UIScreen.main.bounds.size
        let landscape = min(size.width, size.height) / max(size.width, size.height)
        return orientationControl.selectedSegmentIndex == 1 ? 1 / landscape : landscape
    }
    private func configureDisplay(_ config: inout ReceiverConfiguration) {
        let portrait = UIDevice.current.userInterfaceIdiom == .pad && orientationControl.selectedSegmentIndex == 1
        let aspect = displayAspectHeight
        config.rightHandDrive = driveControl.selectedSegmentIndex == 1
        let base = Double(UIDevice.current.userInterfaceIdiom == .pad ? Self.resolutionWidths[max(0, resolutionControl.selectedSegmentIndex)] : 1280)
        config.width = portrait ? Int((base / aspect / 16).rounded()) * 16 : Int(base)
        config.height = portrait ? Int(base) : Int((base * aspect / 16).rounded()) * 16
        if UIDevice.current.userInterfaceIdiom == .pad {
            config.physicalWidthMM = Self.interfaceWidthsMM[max(0, interfaceSizeControl.selectedSegmentIndex)]
            config.maxFPS = frameRateControl.selectedSegmentIndex == 1 ? 60 : 30
        }
        if let requested = browserRequestedSize {
            let scale = min(1, 1920 / requested.width, 1200 / requested.height)
            config.width = max(320, Int((requested.width * scale / 16).rounded()) * 16)
            config.height = max(240, Int((requested.height * scale / 16).rounded()) * 16)
            videoHeight.isActive = false
            videoHeight = videoSurface.heightAnchor.constraint(equalTo: videoSurface.widthAnchor,
                                                               multiplier: CGFloat(config.height) / CGFloat(config.width))
            videoHeight.priority = .defaultLow
            videoHeight.isActive = true
        }
    }
    @objc private func browserStandbyChanged() {
        UserDefaults.standard.set(browserStandbySwitch.isOn, forKey: "browserStandby")
        if browserStandbySwitch.isOn {
            webDisplay.start()
        } else if !running {
            webDisplay.stop(); webURL = nil
            webAddress.isHidden = true; copyWebAddressButton.isHidden = true
        }
    }
    private func selectTab(_ index: Int) {
        view.endEditing(true)
        activeTab = index
        displayScroll.isHidden = index != 0
        setupScroll.isHidden = index != 1
        activityScroll.isHidden = index != 2
        for button in tabButtons {
            let selected = button.tag == index
            button.tintColor = selected ? .systemBlue : .secondaryLabel
            button.backgroundColor = selected ? UIColor.systemBlue.withAlphaComponent(0.12) : .clear
            button.accessibilityTraits = selected ? [.button, .selected] : [.button]
        }
        if index == 2 { logView.text = lines.joined(separator: "\n") }
        if index == 0, displayedVideo, running, UIDevice.current.userInterfaceIdiom == .pad { showFullscreen() }
    }
    @objc private func selectTabButton(_ sender: UIButton) { selectTab(sender.tag) }
    @objc private func dismissKeyboard() { view.endEditing(true) }
    private func revealSettings() { selectTab(1) }
    @objc private func selectMode(_ sender: UIButton) {
        guard !running else { return }
        modeControl.selectedSegmentIndex = sender.tag
        modeChanged()
    }
    @objc private func showWelcome() {
        let welcome = WelcomeViewController(isPad: UIDevice.current.userInterfaceIdiom == .pad)
        welcome.onDone = { UserDefaults.standard.set(true, forKey: "hasSeenWelcomeV2") }
        present(welcome, animated: true)
    }
    @objc private func driveChanged() {
        UserDefaults.standard.set(driveControl.selectedSegmentIndex == 1, forKey: "rightHandDrive")
    }
    @objc private func orientationChanged() {
        guard !running else { return }
        UserDefaults.standard.set(orientationControl.selectedSegmentIndex == 1, forKey: "portraitDisplay")
        videoHeight.isActive = false
        videoHeight = videoSurface.heightAnchor.constraint(equalTo: videoSurface.widthAnchor, multiplier: displayAspectHeight)
        videoHeight.priority = .defaultLow
        videoHeight.isActive = true
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        guard fullscreenContainer != nil, UIDevice.current.userInterfaceIdiom == .pad else { return .all }
        return orientationControl.selectedSegmentIndex == 1 ? .portrait : .landscape
    }
    @objc private func showFullscreen() {
        guard displayedVideo, fullscreenContainer == nil else { return }
        view.endEditing(true)
        contentStack.removeArrangedSubview(videoSurface); videoSurface.removeFromSuperview(); videoHeight.isActive = false
        let container = UIView(); container.backgroundColor = .black; container.translatesAutoresizingMaskIntoConstraints = false
        fullscreenContainer = container; view.addSubview(container); container.addSubview(videoSurface)
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        let settings = UIButton(type: .system); settings.configuration = .filled()
        settings.setImage(UIImage(systemName: "gearshape.fill"), for: .normal)
        settings.alpha = CGFloat(UserDefaults.standard.object(forKey: "overlayOpacity") as? Float ?? 0.5)
        settings.tag = 7701
        settings.accessibilityLabel = "TDS Car Kit menu"
        settings.showsMenuAsPrimaryAction = true
        settings.menu = UIMenu(children: [
            UIAction(title: "Back to CarPlay", image: UIImage(systemName: "car")) { [weak self] _ in self?.backToCarPlay() },
            UIAction(title: "Pause CarPlay", image: UIImage(systemName: "pause.circle")) { [weak self] _ in self?.pauseConnection() },
            UIAction(title: "Stop", image: UIImage(systemName: "stop.circle"), attributes: .destructive) { [weak self] _ in self?.stopEverything() },
            UIAction(title: "Settings", image: UIImage(systemName: "gearshape")) { [weak self] _ in self?.showConnectionSettings() }])
        settings.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(settings)
        NSLayoutConstraint.activate([settings.widthAnchor.constraint(equalToConstant: 44), settings.heightAnchor.constraint(equalToConstant: 44)])
        fullscreenConstraints = [container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor), container.topAnchor.constraint(equalTo: view.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor), videoSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            videoSurface.trailingAnchor.constraint(equalTo: container.trailingAnchor), videoSurface.topAnchor.constraint(equalTo: container.topAnchor),
            videoSurface.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            settings.bottomAnchor.constraint(equalTo: container.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            // Opposite the CarPlay dock: the dock sits on the driver's side.
            driveControl.selectedSegmentIndex == 1
                ? settings.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 8)
                : settings.trailingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.trailingAnchor, constant: -8)]
        NSLayoutConstraint.activate(fullscreenConstraints)
        navigationController?.setNavigationBarHidden(true, animated: false)
        setNeedsStatusBarAppearanceUpdate(); setNeedsUpdateOfHomeIndicatorAutoHidden()
        if ownedByReceiver { showCarKitPanel() }
        if UIDevice.current.userInterfaceIdiom == .pad {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: supportedInterfaceOrientations)) { [weak self] _ in
                self?.log("Rotate the iPad to the selected orientation for the full-screen display")
            }
        }
    }
    @objc private func showConnectionSettings() { hideFullscreen(); revealSettings() }
    @objc private func hideFullscreen() {
        guard let container = fullscreenContainer else { return }
        NSLayoutConstraint.deactivate(fullscreenConstraints); fullscreenConstraints = []
        videoSurface.removeFromSuperview(); container.removeFromSuperview(); fullscreenContainer = nil
        let index = contentStack.arrangedSubviews.firstIndex(of: fullscreenButton) ?? contentStack.arrangedSubviews.count
        contentStack.insertArrangedSubview(videoSurface, at: index); videoHeight.isActive = true
        navigationController?.setNavigationBarHidden(false, animated: false)
        setNeedsUpdateOfSupportedInterfaceOrientations()
        setNeedsStatusBarAppearanceUpdate(); setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
    @objc private func networkNameChanged() {
        passwordField.text = ""; openNetworkSwitch.isOn = false; passwordStatus.text = ""
        refreshNetworkSummary()
    }
    @objc private func loadWiFiPassword() {
        do {
            if let saved = try WiFiCredentials.password(for: ssidField.text ?? "") {
                passwordField.text = saved; openNetworkSwitch.isOn = saved.isEmpty
                passwordStatus.text = "Saved Wi-Fi details loaded from Keychain"
            }
        } catch { passwordStatus.text = "Could not read saved Wi-Fi password. Enter it below." }
    }
    private func refreshNetworkSummary() {
        if UIDevice.current.userInterfaceIdiom == .phone, ReceiverConfiguration.personalHotspotAddress() != nil {
            let saved = !(ssidField.text ?? "").isEmpty && (!(passwordField.text ?? "").isEmpty || openNetworkSwitch.isOn)
            networkSummary.text = saved ? "Personal Hotspot detected · saved CarPlay profile ready" : "Personal Hotspot detected · save a Wi-Fi profile in Settings first"
        } else if needsNetworkDetails, let ssid = ssidField.text, !ssid.isEmpty {
            networkSummary.text = "CarPlay network: \(ssid)"
        } else { networkSummary.text = "Your iPhone will find this display as “\(nameField.text ?? "TDS Car Kit")”." }
    }
    @objc private func detectNetwork() { refreshCurrentNetwork(requestPermission: true) }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard awaitingNetworkPermission else { return }
        awaitingNetworkPermission = false
        refreshCurrentNetwork(requestPermission: false)
    }
    private func refreshCurrentNetwork(requestPermission: Bool) {
        guard canDetectWiFiName, !running, !fetchingNetwork, needsNetworkDetails else { return }
        if UIDevice.current.userInterfaceIdiom == .phone, ReceiverConfiguration.personalHotspotAddress() != nil {
            loadWiFiPassword(); refreshNetworkSummary(); return
        }
        let authorization = locationManager.authorizationStatus
        if authorization == .notDetermined, requestPermission {
            awaitingNetworkPermission = true; locationManager.requestWhenInUseAuthorization(); return
        }
        guard authorization == .authorizedWhenInUse || authorization == .authorizedAlways else {
            if requestPermission { networkSummary.text = "Allow Location access in Settings to detect Wi-Fi, or enter the network manually." }
            return
        }
        fetchingNetwork = true
        let previousSSID = ssidField.text
        NEHotspotNetwork.fetchCurrent { [weak self] network in
            DispatchQueue.main.async {
                guard let self else { return }; self.fetchingNetwork = false
                guard !self.running, self.ssidField.text == previousSSID else { return }
                guard let network else {
                    if requestPermission { self.networkSummary.text = "Wi-Fi name unavailable. Keep the saved profile or enter it manually." }
                    return
                }
                if self.ssidField.text != network.ssid {
                    self.ssidField.text = network.ssid; self.networkNameChanged(); self.loadWiFiPassword()
                }
                self.refreshNetworkSummary()
            }
        }
    }
    @objc private func forgetWiFiPassword() {
        do {
            try WiFiCredentials.forget(ssidField.text ?? ""); passwordField.text = ""
            passwordStatus.text = "Saved password removed from this device"
        } catch { passwordStatus.text = "Could not remove the saved password." }
    }
    private func saveSettings(_ config: ReceiverConfiguration) -> Bool {
        do { if needsNetworkDetails { try WiFiCredentials.save(config.password, for: config.ssid) } }
        catch { statusLabel.text = "Could not save the Wi-Fi password securely. Please retry."; return false }
        if needsNetworkDetails {
            passwordStatus.text = "Wi-Fi password saved in Keychain"
            UserDefaults.standard.set(config.ssid, forKey: "wifiSSID")
            UserDefaults.standard.set(Int(config.wifiChannel), forKey: "wifiChannel")
        }
        UserDefaults.standard.set(audioSwitch.isOn, forKey: "speakerAudio")
        if modeControl.selectedSegmentIndex != 2 { UserDefaults.standard.set(config.name, forKey: "receiverName") }
        return true
    }
    private func loadIdentity() {
        do {
            guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Identity") else { return }
            identity = try AccessoryIdentity(certificateChain: Data(contentsOf: folder.appendingPathComponent("certificate.p7b")),
                leafCertificate: Data(contentsOf: folder.appendingPathComponent("leaf.cer")),
                privateKeyX963: Data(contentsOf: folder.appendingPathComponent("private.x963")))
            statusLabel.text = "Ready to connect"
            log("Certificate and private key match; ECDSA challenge self-test passed")
        } catch {
            statusLabel.text = "Local identity missing or invalid"; startButton.isEnabled = false
            log("Add accessory authentication files to .local/Identity before building. Identity error: \(error.localizedDescription)")
        }
    }
    @objc private func toggleReceiver() {
        if running {
            // Pause is the main button while connected; Stop is the separate button below it.
            if modeControl.selectedSegmentIndex == 2 || UIDevice.current.userInterfaceIdiom == .pad { pauseConnection() } else { stop() }
            return
        }
        userStopped = false
        if paused { resumeConnection(); return }
        if !running, modeControl.selectedSegmentIndex != 2 {
            ipField.text = ReceiverConfiguration.personalHotspotAddress() ?? ReceiverConfiguration.localIPv4Addresses().first
        }
        let savedChannel = UInt8(channelField.text ?? "") ?? 36
        let channel: UInt8 = (1...196).contains(savedChannel) ? savedChannel : 36
        guard !needsNetworkDetails || openNetworkSwitch.isOn || !(passwordField.text ?? "").isEmpty else {
            statusLabel.text = "Enter the Wi-Fi password, or select Open network if it has no password."
            revealSettings(); passwordField.becomeFirstResponder(); return
        }
        let password = !needsNetworkDetails || openNetworkSwitch.isOn ? "" : (passwordField.text ?? "")
        if modeControl.selectedSegmentIndex == 2 {
            guard let identity, let target = remoteTarget else {
                statusLabel.text = "Choose the iPad receiver first. Keep both devices on the same Wi-Fi."; return
            }
            var config = ReceiverConfiguration(name: target.name, address: target.address,
                ssid: ssidField.text ?? "", password: password, port: target.port,
                wifiChannel: channel, audioEnabled: false, deviceID: target.deviceID)
            config.wifiSecurityType = securityControl.selectedSegmentIndex == 0 ? 2 : 3
            do { try config.validate(requiresLocalAddress: false) } catch {
                revealSettings(); statusLabel.text = error.localizedDescription; return
            }
            guard saveSettings(config) else { return }
            view.endEditing(true); running = true; modeControl.isEnabled = false; setEditing(false)
            receiverPicker.isEnabled = false; receiverBrowser.stop()
            UIApplication.shared.isIdleTimerDisabled = true
            startButton.setTitle("Pause CarPlay", for: .normal); stopButton.isHidden = false
            if browserStandbySwitch.isOn { webDisplay.setReceiverState("busy", message: "An iPad connection is active. Stop it in the iPhone app first.") }
            log("Requesting this iPhone’s CarPlay on \(target.name) at \(target.address):\(target.port)")
            UserDefaults.standard.set(target.deviceID, forKey: "lastReceiverID")
            UserDefaults.standard.set(target.address, forKey: "lastReceiverAddress")
            stableTimer?.invalidate()
            stableTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in self?.retryCount = 0 }
            watchedTargetLost = false; watchBrowser.start()
            // Announce this phone first so the iPad lets it pair, then request CarPlay.
            SessionControl.sendHello(to: target.address) { [weak self] _ in
                guard let self, self.running else { return }
                self.sameDevice.start(configuration: config, identity: identity, expectsLocalControl: false)
            }
            return
        }
        if modeControl.selectedSegmentIndex == 1 {
            guard let identity else { return }
            var config = ReceiverConfiguration(name: nameField.text ?? "TDS Car Kit", address: ReceiverConfiguration.personalHotspotAddress() ?? ReceiverConfiguration.localIPv4Addresses().first ?? "127.0.0.1",
                ssid: ssidField.text ?? "", password: password, wifiChannel: channel, audioEnabled: audioSwitch.isOn,
                deviceID: ReceiverConfiguration.persistentDeviceID())
            configureDisplay(&config)
            do { try config.validate() } catch {
                revealSettings(); statusLabel.text = error.localizedDescription; return
            }
            guard saveSettings(config) else { return }
            view.endEditing(true)
            running = true; modeControl.isEnabled = false; setEditing(false)
            startButton.setTitle("Pause CarPlay", for: .normal); stopButton.isHidden = false
            statusLabel.text = "Starting local CarPlay receiver…"
            UIApplication.shared.isIdleTimerDisabled = true
            webDisplay.size = CGSize(width: config.width, height: config.height)
            webDisplay.start()
            webDisplay.setReceiverState("starting", message: "Waiting for CarPlay video from this iPhone…")
            receiver.onListening = { [weak self] port in
                guard let self, self.running else { return }
                var live = config; live.port = port
                self.controlBrowser.start()
                self.sameDevice.start(configuration: live, identity: identity)
            }
            receiver.start(configuration: config, identity: identity)
            return
        }
        guard let identity else { return }
        var config = ReceiverConfiguration(name: nameField.text ?? "TDS Car Kit", address: ipField.text ?? "",
            ssid: ssidField.text ?? "", password: password, wifiChannel: channel, audioEnabled: audioSwitch.isOn, deviceID: ReceiverConfiguration.persistentDeviceID())
        configureDisplay(&config)
        config.allowNewController = allowPairSwitch.isOn
        do { try config.validate(requiresWiFiCredentials: needsNetworkDetails) } catch {
            statusLabel.text = error.localizedDescription
            log("Cannot start: \(error.localizedDescription)")
            revealSettings(); if config.ssid.isEmpty { ssidField.becomeFirstResponder() }
            return
        }
        guard saveSettings(config) else { return }
        view.endEditing(true)
        running = true; modeControl.isEnabled = false; setEditing(false); startButton.setTitle("Pause CarPlay", for: .normal); stopButton.isHidden = false
        UIApplication.shared.isIdleTimerDisabled = true; statusLabel.text = "Starting native listener…"
        webDisplay.size = CGSize(width: config.width, height: config.height)
        webDisplay.start()
        webDisplay.setReceiverState("starting", message: "Waiting for CarPlay video…")
        receiver.onListening = { [weak self] port in
            guard let self, self.running else { return }
            var live = config; live.port = port
            self.statusLabel.text = "Waiting for your iPhone"
            if self.bluetoothSetupSwitch.isOn { self.bluetooth.start(configuration: live) }
        }
        receiver.start(configuration: config, identity: identity)
    }
    private func stop() {
        hideFullscreen(); fullscreenButton.isHidden = true; navigationItem.rightBarButtonItem = nil
        displayedVideo = false; videoSurface.reset(); videoSurface.isHidden = true
        if browserRequestedSize != nil {
            videoHeight.isActive = false
            videoHeight = videoSurface.heightAnchor.constraint(equalTo: videoSurface.widthAnchor, multiplier: displayAspectHeight)
            videoHeight.priority = .defaultLow
            videoHeight.isActive = true
        }
        watchBrowser.stop(); stableTimer?.invalidate(); lostCheck?.cancel()
        running = false; receiver.onListening = nil; bluetooth.stop(); sameDevice.stop(); controlBrowser.stop(); receiver.stop()
        browserRequestedSize = nil
        webDisplay.resetStream()
        if browserStandbySwitch.isOn {
            webDisplay.setReceiverState("ready", message: "Tap Connect CarPlay to start.")
        } else {
            webDisplay.stop(); webAddress.isHidden = true; copyWebAddressButton.isHidden = true; webURL = nil
        }
        receiverBrowser.stop()
        modeControl.isEnabled = true
        UIApplication.shared.isIdleTimerDisabled = false; setEditing(true)
        modeChanged()
        statusLabel.text = identity == nil ? "Setup required" : "Disconnected"
        log("Receiver stopped")
    }
    @objc private func modeChanged() {
        UserDefaults.standard.set(modeControl.selectedSegmentIndex, forKey: "connectionMode")
        let local = modeControl.selectedSegmentIndex == 1
        let remote = modeControl.selectedSegmentIndex == 2
        for card in modeCards {
            let selected = card.tag == modeControl.selectedSegmentIndex
            card.backgroundColor = selected ? .systemBlue.withAlphaComponent(0.12) : .secondarySystemGroupedBackground
            card.layer.borderColor = selected ? UIColor.systemBlue.cgColor : UIColor.separator.cgColor
            card.accessibilityTraits = selected ? [.button, .selected] : [.button]
        }
        receiverBrowser.stop(); remoteTarget = nil
        receiverPicker.isHidden = !remote
        if remote {
            receiverPicker.menu = nil; receiverPicker.isEnabled = false
            receiverPicker.setTitle("Searching for iPad receivers…", for: .normal)
            receiverBrowser.start()
        }
        heading.text = remote ? "Connect to iPad" : local ? "CarPlay on this iPhone" : "Your CarPlay display"
        explanation.text = remote ? "Choose your iPad and send CarPlay to its screen."
            : local ? "Display CarPlay here or in your car’s web browser." : "Navigation, music and touch control from your iPhone."
        connectionHelp.text = remote
            ? "Use the same Wi-Fi, or connect the iPad to this iPhone’s Personal Hotspot."
            : local ? "Start CarPlay here, then open the browser link shown below on the same Wi-Fi. Keep this app open."
            : "Start the display here, then open TDS Car Kit on your iPhone to connect."
        driveRow.isHidden = remote
        hotspotNote.isHidden = !needsNetworkDetails
        wifiWhy.isHidden = !needsNetworkDetails
        networkButton.isHidden = !needsNetworkDetails || !canDetectWiFiName
        refreshNetworkSummary()
        orientationRow.isHidden = remote || UIDevice.current.userInterfaceIdiom != .pad
        bluetoothSetupRow.isHidden = local || remote
        networkFields.enumerated().forEach { index, field in
            field.isHidden = ((local || remote) && index < 2) || (remote && index == 5)
                || (!needsNetworkDetails && (2...4).contains(index))
        }
        passwordStatus.isHidden = !needsNetworkDetails; forgetPasswordButton.isHidden = !needsNetworkDetails
        startButton.isEnabled = identity != nil
        startButton.setTitle(remote ? "Connect to iPad" : local ? "Start on this iPhone" : "Start CarPlay display", for: .normal)
        statusLabel.text = identity == nil ? "Setup required" : remote ? "Choose your display" : "Ready"
        stopButton.isHidden = !(running || paused)
        if paused { startButton.setTitle("Resume CarPlay", for: .normal); statusLabel.text = "Paused" }
        else if userStopped { statusLabel.text = "Stopped" }
        refreshCurrentNetwork(requestPermission: false)
    }
    private func setEditing(_ value: Bool) {
        [nameField, ipField, ssidField, passwordField, channelField].forEach { $0.isEnabled = value }
        openNetworkSwitch.isEnabled = value
        audioSwitch.isEnabled = value
        orientationControl.isEnabled = value
        [resolutionControl, interfaceSizeControl, frameRateControl].forEach { $0.isEnabled = value }
        driveControl.isEnabled = value
        networkButton.isEnabled = value
        bluetoothSetupSwitch.isEnabled = value
        forgetPasswordButton.isEnabled = value
        modeCards.forEach { $0.isEnabled = value }
    }
    @objc private func foregrounded() {
        sessionControl.start()
        if running {
            // The video layer fails while in the background; ask for a fresh frame.
            videoSurface.recover()
            return
        }
        ipField.text = ReceiverConfiguration.personalHotspotAddress() ?? ReceiverConfiguration.localIPv4Addresses().first
        autoConnectPending = true; retryCount = 0
        modeChanged()
        if browserStandbySwitch.isOn { webDisplay.start() }
        autoStartReceiverIfNeeded()
    }
    @objc private func backgrounded() {
        if running { return }   // stay connected; the keep-alive is already running
        webDisplay.stop(); webURL = nil; webAddress.isHidden = true; copyWebAddressButton.isHidden = true
        receiverBrowser.stop()
    }
    @objc private func autoChanged() {
        UserDefaults.standard.set(autoSwitch.isOn, forKey: "autoConnect")
        if autoSwitch.isOn { autoConnectPending = true; autoStartReceiverIfNeeded(); if !running { modeChanged() } }
    }
    @objc private func displaySettingsChanged() {
        let defaults = UserDefaults.standard
        defaults.set(Self.resolutionWidths[resolutionControl.selectedSegmentIndex], forKey: "displayWidth")
        defaults.set(Self.interfaceWidthsMM[interfaceSizeControl.selectedSegmentIndex], forKey: "displayPhysicalMM")
        defaults.set(frameRateControl.selectedSegmentIndex == 1 ? 60 : 30, forKey: "displayFPS")
    }
    /// iPad: start the receiver as soon as the app is open.
    private func autoStartReceiverIfNeeded() {
        guard UIDevice.current.userInterfaceIdiom == .pad, autoSwitch.isOn, !running, !paused, !userStopped, identity != nil else { return }
        log("Starting the display automatically")
        toggleReceiver()
    }
    /// iPhone: connect to the last iPad used (or the only one found).
    private func autoConnectIfPossible(_ targets: [TDSCarKitReceiverBrowser.Target]) {
        guard UIDevice.current.userInterfaceIdiom == .phone, autoSwitch.isOn || resumeRequested, autoConnectPending, !running, !paused, !userStopped,
              modeControl.selectedSegmentIndex == 2, !targets.isEmpty,
              Date().timeIntervalSince(lastAutoAttempt) > 4 else { return }
        let last = UserDefaults.standard.string(forKey: "lastReceiverID") ?? ""
        // Only the iPad chosen before (never a stranger's receiver on shared Wi-Fi).
        guard !last.isEmpty, let target = targets.first(where: { $0.deviceID.caseInsensitiveCompare(last) == .orderedSame }) else { return }
        autoConnectPending = false; resumeRequested = false; lastAutoAttempt = Date()
        remoteTarget = target
        receiverPicker.setTitle("\(target.name) · \(target.address)", for: .normal)
        log("Connecting automatically to \(target.name)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.running, self.remoteTarget == target else { return }
            self.toggleReceiver()
        }
    }
    /// While connected, a receiver that disappears and comes back (the iPad app
    /// was closed or restarted) means the session is gone: reconnect.
    private func watchedTargetsChanged(_ targets: [TDSCarKitReceiverBrowser.Target]) {
        guard running, modeControl.selectedSegmentIndex == 2,
              let id = UserDefaults.standard.string(forKey: "lastReceiverID") else { return }
        let present = targets.contains { $0.deviceID.caseInsensitiveCompare(id) == .orderedSame }
        if !present {
            // Only count it lost if it stays gone (ignore brief mDNS blips and other receivers).
            guard lostCheck == nil, !watchedTargetLost else { return }
            let check = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lostCheck = nil
                self.watchedTargetLost = true; self.log("iPad display went away; waiting for it to return")
            }
            lostCheck = check
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: check)
            return
        }
        lostCheck?.cancel(); lostCheck = nil
        guard watchedTargetLost, autoSwitch.isOn, !paused, !userStopped else { return }
        watchedTargetLost = false
        log("iPad display is back; reconnecting")
        endSessionOnIPad()
        stop(); autoConnectPending = true; lastAutoAttempt = .distantPast
        modeChanged()
    }
    /// Ends CarPlay and holds off automatic reconnects until Resume.
    private func pauseConnection() {
        paused = true
        retryTimer?.invalidate(); retryTimer = nil; resumeRequested = false; autoConnectPending = false
        if UIDevice.current.userInterfaceIdiom == .phone {
            if running { stop() }
            endSessionOnIPad()   // always: the iPad may still be streaming even if we are not "running"
        } else if running { stop() }
        log("CarPlay paused")
        modeChanged()
    }
    /// Stop: end CarPlay and turn the connection off. Nothing restarts by itself until
    /// the user taps Start/Connect, runs Start TDS Car Kit, or relaunches the app.
    @objc private func stopEverything() {
        userStopped = true; paused = false
        retryTimer?.invalidate(); retryTimer = nil; resumeRequested = false; autoConnectPending = false
        ownedByReceiver = false
        if UIDevice.current.userInterfaceIdiom == .phone { endSessionOnIPad() }
        if running { stop() }
        log("CarPlay stopped")
        modeChanged()
    }
    /// Tells the last iPad to hang up (iOS streams to it directly, so stopping here is not enough).
    private func endSessionOnIPad() {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let address = remoteTarget?.address ?? UserDefaults.standard.string(forKey: "lastReceiverAddress") else { return }
        SessionControl.sendEndSession(to: address) { [weak self] ok in
            self?.log(ok ? "Asked the iPad to end CarPlay" : "Could not reach the iPad to end CarPlay")
        }
    }
    /// Retries with growing gaps (2, 5, 15, 30, 60 s), then gives up until the app is reopened.
    private func scheduleRetry(_ reason: String) {
        guard UIDevice.current.userInterfaceIdiom == .phone, autoSwitch.isOn, !paused, !userStopped else { return }
        let delays: [TimeInterval] = [2, 5, 15, 30, 60]
        guard retryCount < delays.count else { log("\(reason); stopped retrying. Open the app or run Start TDS Car Kit to try again."); return }
        let delay = delays[retryCount]; retryCount += 1
        log("\(reason); retrying in \(Int(delay)) s (attempt \(retryCount) of \(delays.count))")
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, !self.running, !self.paused else { return }
            self.autoConnectPending = true; self.lastAutoAttempt = .distantPast
            self.modeChanged()
        }
    }
    @objc private func backToCarPlay() {
        showFullscreen()
        if ownedByReceiver { hideCarKitPanel(); receiver.requestUI() }
    }
    @objc private func securityChanged() {
        UserDefaults.standard.set(securityControl.selectedSegmentIndex == 0 ? 2 : 3, forKey: "wifiSecurityType")
    }
    private func resumeConnection() {
        paused = false; retryCount = 0
        log("Resuming CarPlay")
        if UIDevice.current.userInterfaceIdiom == .pad { toggleReceiver(); return }
        if modeControl.selectedSegmentIndex != 2 { modeControl.selectedSegmentIndex = 2 }
        resumeRequested = true; autoConnectPending = true; lastAutoAttempt = .distantPast
        modeChanged()
    }
    /// iPad: the iPhone asked to end the session. Hang up, then listen again.
    private func remoteEndedSession() {
        guard running, !paused else { return }
        log("iPhone ended the CarPlay session")
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.running, !self.paused, self.identity != nil else { return }
            self.toggleReceiver()
        }
    }
    /// Shown when the TDS Car Kit icon on the CarPlay Home Screen is tapped.
    private func showCarKitPanel() {
        guard let container = fullscreenContainer, container.viewWithTag(7702) == nil else { return }
        let panel = UIView(); panel.tag = 7702
        panel.backgroundColor = UIColor.black.withAlphaComponent(0.92)
        panel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(panel)
        func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> UIButton {
            var config = UIButton.Configuration.filled(); config.title = title
            config.image = UIImage(systemName: symbol); config.imagePadding = 10; config.cornerStyle = .large
            config.contentInsets = NSDirectionalEdgeInsets(top: 20, leading: 28, bottom: 20, trailing: 28)
            return UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        }
        let title = UILabel(); title.text = "TDS Car Kit"; title.font = .preferredFont(forTextStyle: .largeTitle); title.textColor = .white
        let back = button("Back to CarPlay", "car.fill") { [weak self] in self?.backToCarPlay() }
        let pause = button("Pause CarPlay", "pause.circle") { [weak self] in self?.pauseConnection() }
        let settings = button("Settings", "gearshape") { [weak self] in self?.showConnectionSettings() }
        let stopAll = button("Stop", "stop.circle") { [weak self] in self?.stopEverything() }
        pause.configuration?.baseBackgroundColor = .systemGray; settings.configuration?.baseBackgroundColor = .systemGray
        stopAll.configuration?.baseBackgroundColor = .systemRed
        let stack = UIStackView(arrangedSubviews: [title, back, pause, stopAll, settings])
        stack.axis = .vertical; stack.spacing = 18; stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(stack)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: container.leadingAnchor), panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            panel.topAnchor.constraint(equalTo: container.topAnchor), panel.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: panel.centerXAnchor), stack.centerYAnchor.constraint(equalTo: panel.centerYAnchor)])
    }
    private func hideCarKitPanel() { fullscreenContainer?.viewWithTag(7702)?.removeFromSuperview() }
    @objc private func overlayOpacityChanged() {
        UserDefaults.standard.set(overlayOpacitySlider.value, forKey: "overlayOpacity")
        fullscreenContainer?.viewWithTag(7701)?.alpha = CGFloat(overlayOpacitySlider.value)
    }
    @objc private func handleCommand(_ note: Notification) {
        guard let raw = note.object as? String, let command = CarKitCommands.Command(rawValue: raw) else { return }
        CarKitCommands.pending = nil
        perform(command)
    }
    private func perform(_ command: CarKitCommands.Command) {
        switch command {
        case .pause:
            log("Pause requested from Shortcuts")
            pauseConnection()
        case .stop:
            log("Stop requested from Shortcuts")
            stopEverything()
        case .start:
            log("Start requested from Shortcuts")
            paused = false; userStopped = false
            if UIDevice.current.userInterfaceIdiom == .pad {
                if !running, identity != nil { toggleReceiver() }
            } else {
                if running { endSessionOnIPad(); stop() }
                if modeControl.selectedSegmentIndex != 2 { modeControl.selectedSegmentIndex = 2 }
                resumeRequested = true; retryCount = 0
                autoConnectPending = true; lastAutoAttempt = .distantPast
                modeChanged()
            }
        }
    }
    @objc private func copyLog() { UIPasteboard.general.string = lines.joined(separator: "\n") }
    @objc private func copyWebAddress() { UIPasteboard.general.string = webURL }
    private func log(_ message: String) {
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        lines.append("\(timestamp)  \(message)"); if lines.count > 200 { lines.removeFirst(lines.count - 200) }
        if activeTab == 2 { logView.text = lines.joined(separator: "\n") }
        if activeTab == 2, !logView.text.isEmpty { logView.scrollRangeToVisible(NSRange(location: logView.text.utf16.count - 1, length: 1)) }
        NSLog("[TDSCarKit] %@", message)
    }
}
