// NTFS для Mac - бесплатная запись на флешки и диски NTFS.
// Приложение в строке меню. Движок: ntfs-3g + fuse-t (без драйвера ядра).
// Разработано produmano.kg. Реклама: Агентство Добрых Дел, https://dobroe.agency/

import AppKit
import DiskArbitration
import ServiceManagement
import UserNotifications

let kHelper = "/Library/Application Support/ntfs-mac/ntfs-helper"
let kNTFS3G = "/Library/Application Support/ntfs-mac/bin/ntfs-3g"
let kFuseT = "/usr/local/lib/libfuse-t.dylib"
let kState = "/var/run/ntfs-mac"
let kSudoers = "/etc/sudoers.d/ntfs-mac"
let kAgencyURL = "https://dobroe.agency/"
let kThanksURL = "https://t.me/dobroeagency"
let kDevURL = "https://produmano.kg/"
let kRepoURL = "https://github.com/kolosovtem/ntfs-mac"

// MARK: - Язык (RU / EN)

enum Lang {
    /// "auto" (как в системе), "ru" или "en"
    static var setting: String {
        get { UserDefaults.standard.string(forKey: "lang") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "lang") }
    }
    static var isRu: Bool {
        switch setting {
        case "ru": return true
        case "en": return false
        default: return (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("ru")
        }
    }
}

/// Строка на текущем языке
func L(_ ru: String, _ en: String) -> String { Lang.isRu ? ru : en }

// MARK: - Модель тома

struct NTFSVolume {
    let bsd: String            // disk4s1
    let whole: String          // disk4
    var name: String
    var size: Int64
    var systemMount: String?   // куда подключила macOS (только чтение)
    var isInternal: Bool
}

struct ActiveMount {
    let mountPoint: String
    let pid: Int32
}

enum VolumeState {
    case readOnly, writable, busy, notMounted
}

// MARK: - Помощник (root)

struct HelperResult {
    let ok: Bool
    let code: Int
    let text: String
    let cancelled: Bool
}

enum Helper {
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func run(_ args: [String]) -> HelperResult {
        // 1. Без пароля, если пользователь включил это правило
        if FileManager.default.fileExists(atPath: kSudoers) {
            let r = exec("/usr/bin/sudo", ["-n", kHelper] + args)
            if r.status == 0 || r.out.hasPrefix("OK") || r.out.hasPrefix("ERR") {
                return parse(r.out, status: r.status)
            }
        }
        // 2. Обычный запрос пароля администратора
        let cmd = ([kHelper] + args).map(shellQuote).joined(separator: " ")
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with prompt \"\(L("NTFS для Mac просит пароль, чтобы включить запись на диск.", "NTFS for Mac needs your password to enable writing to the disk."))\" with administrator privileges"
        let r = exec("/usr/bin/osascript", ["-e", script])
        if r.status != 0 {
            if r.err.contains("-128") || r.err.lowercased().contains("cancel") {
                return HelperResult(ok: false, code: -128, text: L("Отменено", "Cancelled"), cancelled: true)
            }
            if r.out.hasPrefix("OK") || r.out.hasPrefix("ERR") { return parse(r.out, status: r.status) }
            return HelperResult(ok: false, code: 1, text: r.err.isEmpty ? L("Не удалось выполнить команду", "Could not run the command") : r.err, cancelled: false)
        }
        return parse(r.out, status: r.status)
    }

    static func parse(_ out: String, status: Int32) -> HelperResult {
        let line = out.split(separator: "\n").last(where: { $0.hasPrefix("OK") || $0.hasPrefix("ERR") }).map(String.init) ?? out
        if line.hasPrefix("OK") {
            return HelperResult(ok: true, code: 0, text: String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces), cancelled: false)
        }
        if line.hasPrefix("ERR") {
            let rest = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let code = Int(parts.first ?? "") ?? 1
            return HelperResult(ok: false, code: code, text: parts.count > 1 ? parts[1] : "", cancelled: false)
        }
        return HelperResult(ok: status == 0, code: Int(status), text: out, cancelled: false)
    }

    static func exec(_ path: String, _ args: [String]) -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o
        p.standardError = e
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (1, "", error.localizedDescription) }
        let od = o.fileHandleForReading.readDataToEndOfFile()
        let ed = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus,
                String(data: od, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                String(data: ed, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: kHelper) &&
        FileManager.default.isExecutableFile(atPath: kNTFS3G) &&
        FileManager.default.fileExists(atPath: kFuseT)
    }

    /// Человеческое объяснение ошибки
    static func explain(_ r: HelperResult) -> String {
        switch r.code {
        case 14:
            return L("Windows на этом диске не завершила работу до конца: спящий режим или включён «Быстрый запуск».\n\nЧтобы не повредить файлы, запись не включена. Подключите диск к компьютеру с Windows и выключите его через «Завершение работы» с зажатой клавишей Shift. Совсем надёжно: в Windows выключить «Быстрый запуск» (Панель управления → Электропитание → Действия кнопок питания).\n\nЧитать файлы с диска можно и сейчас.",
                     "Windows did not shut down completely on this disk: it is hibernated or «Fast Startup» is on.\n\nTo protect your files, writing was not enabled. Connect the disk to the Windows PC and shut it down with «Shut down» while holding Shift. The reliable fix: turn off «Fast Startup» in Windows (Control Panel → Power Options → Choose what the power buttons do).\n\nYou can still read files from the disk.")
        case 15:
            return L("Диск не был безопасно извлечён в Windows. Подключите его к Windows, откройте и безопасно извлеките, затем повторите.",
                     "The disk was not safely ejected in Windows. Connect it to Windows, open it, eject it safely and try again.")
        case 16, 40:
            return L("Диск сейчас занят. Закройте файлы и окна Finder с этого диска и повторите.",
                     "The disk is busy. Close files and Finder windows from this disk and try again.")
        case 12:
            return L("На этом томе не NTFS, или он зашифрован BitLocker. Такие диски приложение не трогает.",
                     "This volume is not NTFS or is encrypted with BitLocker. The app does not touch such disks.")
        case 13:
            return L("Файловая система диска повреждена. Проверьте его в Windows: правый клик по диску → Свойства → Сервис → Проверить. Запись не включена, чтобы не сделать хуже.",
                     "The file system is damaged. Check the disk in Windows: right-click the disk → Properties → Tools → Check. Writing was not enabled to avoid making it worse.")
        case 17:
            return L("Это часть RAID-массива Windows, такие диски не поддерживаются.",
                     "This is part of a Windows RAID array, which is not supported.")
        case 21:
            return L("Не удалось подключить том через fuse-t.\n\(r.text)\n\nПопробуйте переустановить приложение командой из README.",
                     "Could not mount the volume with fuse-t.\n\(r.text)\n\nTry reinstalling the app with the command from the README.")
        case 30:
            return L("Диск не найден. Возможно, его уже вынули.", "Disk not found. It may have been removed.")
        case 31:
            return L("Не удалось создать папку для подключения в /Volumes.", "Could not create a mount folder in /Volumes.")
        case 41, 42:
            return L("Не удалось отключить диск. Не вынимайте его и попробуйте ещё раз.",
                     "Could not unmount the disk. Do not remove it and try again.")
        case 43:
            return L("Не удалось извлечь: закройте файлы с этого диска и повторите.",
                     "Could not eject: close files from this disk and try again.")
        case 50, 51:
            return L("Не хватает компонентов (ntfs-3g или fuse-t). Запустите установку ещё раз.",
                     "Components are missing (ntfs-3g or fuse-t). Run the installer again.")
        case 60:
            return L("Диск защищён от записи переключателем на карте памяти или флешке. Сдвиньте переключатель и вставьте диск заново.",
                     "The disk is write-protected by a switch on the card or flash drive. Move the switch and insert the disk again.")
        case 70:
            return L("Не удалось изменить правило пароля.", "Could not change the password rule.")
        default:
            if Lang.isRu { return r.text.isEmpty ? "Ошибка \(r.code)." : "\(r.text) (код \(r.code))" }
            return "Error code \(r.code)."
        }
    }
}

// MARK: - Приложение

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var session: DASession?
    private var volumes: [String: NTFSVolume] = [:]   // по bsd
    private var busy: Set<String> = []
    private var autoTried: Set<String> = []
    private var lastActive: [String: ActiveMount] = [:]
    private let queue = DispatchQueue(label: "ntfs.helper")
    private var timer: Timer?

    private var autoMode: Bool {
        get { UserDefaults.standard.bool(forKey: "autoMode") }
        set { UserDefaults.standard.set(newValue, forKey: "autoMode") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        startDiskArbitration()
        lastActive = readActive()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }

        if !Helper.installed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showComponentsAlert() }
        } else if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showWelcome() }
        }
    }

    // MARK: DiskArbitration

    private func startDiskArbitration() {
        guard let s = DASessionCreate(kCFAllocatorDefault) else { return }
        session = s
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(s, nil, { disk, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().diskChanged(disk, appeared: true)
        }, ctx)
        DARegisterDiskDisappearedCallback(s, nil, { disk, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().diskGone(disk)
        }, ctx)
        DARegisterDiskDescriptionChangedCallback(s, nil, nil, { disk, _, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().diskChanged(disk, appeared: false)
        }, ctx)
        DASessionScheduleWithRunLoop(s, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    private func diskChanged(_ disk: DADisk, appeared: Bool) {
        guard let bsdC = DADiskGetBSDName(disk) else { return }
        let bsd = String(cString: bsdC)
        guard let desc = DADiskCopyDescription(disk) as? [String: Any] else { return }
        let kind = (desc[kDADiskDescriptionVolumeKindKey as String] as? String ?? "").lowercased()
        if kind != "ntfs" {
            // том перестал быть NTFS (например, переформатировали)
            if volumes[bsd] != nil && !isOurs(bsd) { volumes[bsd] = nil; updateIcon() }
            return
        }
        let name = desc[kDADiskDescriptionVolumeNameKey as String] as? String ?? "NTFS"
        let size = (desc[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0
        let path = (desc[kDADiskDescriptionVolumePathKey as String] as? URL)?.path
        let isInternal = (desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool) ?? false
        var whole = bsd
        if let r = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression) { whole = String(bsd[r]) }
        let isNew = volumes[bsd] == nil
        volumes[bsd] = NTFSVolume(bsd: bsd, whole: whole, name: name.isEmpty ? "NTFS" : name,
                                  size: size, systemMount: path, isInternal: isInternal)
        updateIcon()

        // Автоматический режим: только для внешних дисков, один раз за подключение
        _ = appeared; _ = isNew
        if autoMode && path != nil && !isInternal && !isOurs(bsd) && !busy.contains(bsd) && !autoTried.contains(bsd) {
            autoTried.insert(bsd)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self, self.volumes[bsd] != nil, !self.isOurs(bsd) else { return }
                self.enableWrite(bsd, auto: true)
            }
        }
    }

    private func diskGone(_ disk: DADisk) {
        guard let bsdC = DADiskGetBSDName(disk) else { return }
        let bsd = String(cString: bsdC)
        volumes[bsd] = nil
        autoTried.remove(bsd)
        updateIcon()
    }

    // MARK: Наши подключения (из файлов помощника)

    private func readActive() -> [String: ActiveMount] {
        var res: [String: ActiveMount] = [:]
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: kState) else { return res }
        let mounted = Set(currentMountPoints())
        for f in files where f.hasPrefix("disk") {
            guard let s = try? String(contentsOfFile: kState + "/" + f, encoding: .utf8) else { continue }
            let lines = s.components(separatedBy: "\n")
            guard lines.count >= 2 else { continue }
            let mp = lines[0]
            let pid = Int32(lines[1]) ?? 0
            var alive = false
            if pid > 0 {
                // процесс root: kill вернёт EPERM, но это значит, что он жив
                alive = kill(pid, 0) == 0 || errno == EPERM
            }
            if mounted.contains(mp) || alive {
                res[f] = ActiveMount(mountPoint: mp, pid: pid)
            }
        }
        return res
    }

    private func currentMountPoints() -> [String] {
        var count: Int32 = 0
        var buf: UnsafeMutablePointer<statfs>?
        count = getmntinfo(&buf, MNT_NOWAIT)
        guard count > 0, let b = buf else { return [] }
        return (0..<Int(count)).map { i -> String in
            var m = b[i].f_mntonname
            return withUnsafePointer(to: &m) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
        }
    }

    private func isOurs(_ bsd: String) -> Bool { readActive()[bsd] != nil }

    private func state(of bsd: String) -> VolumeState {
        if busy.contains(bsd) { return .busy }
        if readActive()[bsd] != nil { return .writable }
        if volumes[bsd]?.systemMount != nil { return .readOnly }
        return .notMounted
    }

    private func poll() {
        let now = readActive()
        // том отключили в Finder: сообщаем, когда драйвер дописал данные
        for (bsd, m) in lastActive where now[bsd] == nil && !busy.contains(bsd) {
            let name = (m.mountPoint as NSString).lastPathComponent
            notify(L("Диск «\(name)» отключён", "Disk «\(name)» unmounted"), L("Данные сохранены. Если он больше не нужен, его можно вынимать.", "Data is saved. You can remove it if you no longer need it."))
        }
        lastActive = now
        updateIcon()
    }

    // MARK: Действия

    private func enableWrite(_ bsd: String, auto: Bool = false) {
        guard Helper.installed else { showComponentsAlert(); return }
        guard !busy.contains(bsd) else { return }
        busy.insert(bsd); updateIcon()
        let name = volumes[bsd]?.name ?? bsd
        queue.async {
            let r = Helper.run(["mount", bsd])
            DispatchQueue.main.async {
                self.busy.remove(bsd)
                self.lastActive = self.readActive()
                self.updateIcon()
                if r.ok {
                    self.notify(L("Запись на «\(name)» включена", "Writing to «\(name)» enabled"), L("Можно копировать файлы. Перед тем как вынуть, нажмите «Извлечь» в меню NTFS.", "You can copy files now. Before removing it, click «Eject» in the NTFS menu."))
                    if !auto, !r.text.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: r.text)) }
                } else if !r.cancelled {
                    if r.code == 60 { self.lastActive = self.readActive() }
                    self.alert(L("Не удалось включить запись на «\(name)»", "Could not enable writing to «\(name)»"), Helper.explain(r))
                }
            }
        }
    }

    private func disableWrite(_ bsd: String) {
        guard !busy.contains(bsd) else { return }
        busy.insert(bsd); updateIcon()
        queue.async {
            let r = Helper.run(["unmount", bsd])
            DispatchQueue.main.async {
                self.busy.remove(bsd)
                self.lastActive = self.readActive()
                self.updateIcon()
                if !r.ok && !r.cancelled { self.alert(L("Не удалось выключить запись", "Could not disable writing"), Helper.explain(r)) }
            }
        }
    }

    private func eject(_ bsd: String) {
        guard !busy.contains(bsd) else { return }
        let name = volumes[bsd]?.name ?? bsd
        busy.insert(bsd); updateIcon()
        let ours = isOurs(bsd)
        queue.async {
            let r: HelperResult
            if ours || self.hasOursOnSameDisk(bsd) {
                r = Helper.run(["eject", bsd])
            } else {
                // наших томов нет - пароль не нужен
                let whole = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(bsd[$0]) } ?? bsd
                let e = Helper.exec("/usr/sbin/diskutil", ["eject", whole])
                r = HelperResult(ok: e.status == 0, code: e.status == 0 ? 0 : 43,
                                 text: "", cancelled: false)
            }
            DispatchQueue.main.async {
                self.busy.remove(bsd)
                self.lastActive = self.readActive()
                self.updateIcon()
                if r.ok {
                    self.notify(L("«\(name)» можно вынимать", "«\(name)» can be removed"), L("Все данные записаны на диск.", "All data has been written to the disk."))
                } else if !r.cancelled {
                    self.alert(L("Не удалось извлечь «\(name)»", "Could not eject «\(name)»"), Helper.explain(r))
                }
            }
        }
    }

    private func hasOursOnSameDisk(_ bsd: String) -> Bool {
        let whole = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(bsd[$0]) } ?? bsd
        return readActive().keys.contains { $0 == whole || $0.hasPrefix(whole + "s") }
    }

    // MARK: Меню

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let anyWritable = !readActive().isEmpty
        let anyBusy = !busy.isEmpty
        let symbol = anyBusy ? "externaldrive.badge.timemachine" : (anyWritable ? "externaldrive.badge.checkmark" : "externaldrive")
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "NTFS")
            ?? NSImage(systemSymbolName: "externaldrive", accessibilityDescription: "NTFS") {
            img.isTemplate = true
            button.image = img
            button.title = ""
        } else {
            button.image = nil
            button.title = "NTFS"
        }
        button.toolTip = anyWritable ? L("NTFS для Mac: запись включена", "NTFS for Mac: writing enabled") : L("NTFS для Mac", "NTFS for Mac")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let active = readActive()

        let title = NSMenuItem(title: L("NTFS для Mac", "NTFS for Mac"), action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        if !Helper.installed {
            menu.addItem(item(L("⚠️ Не установлены компоненты…", "⚠️ Components not installed…"), #selector(componentsClicked)))
            menu.addItem(.separator())
        }

        // Тома: системные NTFS + наши (после нашего подключения macOS уже не считает их томами)
        var list = volumes
        for (bsd, m) in active where list[bsd] == nil {
            let whole = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(bsd[$0]) } ?? bsd
            list[bsd] = NTFSVolume(bsd: bsd, whole: whole, name: (m.mountPoint as NSString).lastPathComponent,
                                   size: 0, systemMount: nil, isInternal: false)
        }
        let sorted = list.values.sorted { $0.bsd.localizedStandardCompare($1.bsd) == .orderedAscending }

        if sorted.isEmpty {
            let none = NSMenuItem(title: L("Вставьте флешку или диск с Windows (NTFS)", "Insert a Windows (NTFS) flash drive or disk"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }

        for v in sorted {
            let st = state(of: v.bsd)
            let sizeText = v.size > 0 ? " · " + ByteCountFormatter.string(fromByteCount: v.size, countStyle: .file) : ""
            let head = NSMenuItem(title: "\(v.name)\(sizeText)", action: nil, keyEquivalent: "")
            head.image = NSImage(systemSymbolName: v.isInternal ? "internaldrive" : "externaldrive", accessibilityDescription: nil)
            head.isEnabled = false
            menu.addItem(head)

            let stText: String
            switch st {
            case .writable: stText = L("✅ Запись включена", "✅ Writing enabled")
            case .readOnly: stText = L("🔒 Только чтение", "🔒 Read-only")
            case .busy: stText = L("⏳ Подождите…", "⏳ Please wait…")
            case .notMounted: stText = L("Не подключён", "Not mounted")
            }
            let s = NSMenuItem(title: stText, action: nil, keyEquivalent: "")
            s.isEnabled = false
            s.indentationLevel = 1
            menu.addItem(s)

            if st == .readOnly || st == .notMounted {
                menu.addItem(item(L("Разрешить запись", "Enable writing"), #selector(enableClicked(_:)), v.bsd, indent: 1))
            }
            if st == .writable {
                menu.addItem(item(L("Открыть в Finder", "Open in Finder"), #selector(openClicked(_:)), v.bsd, indent: 1))
                menu.addItem(item(L("Выключить запись", "Disable writing"), #selector(disableClicked(_:)), v.bsd, indent: 1))
            } else if st == .readOnly {
                menu.addItem(item(L("Открыть в Finder", "Open in Finder"), #selector(openClicked(_:)), v.bsd, indent: 1))
            }
            if st != .busy {
                menu.addItem(item(L("Извлечь", "Eject"), #selector(ejectClicked(_:)), v.bsd, indent: 1))
            }
            menu.addItem(.separator())
        }
        if sorted.isEmpty { menu.addItem(.separator()) }

        let a = item(L("Включать запись автоматически", "Enable writing automatically"), #selector(toggleAuto))
        a.state = autoMode ? .on : .off
        menu.addItem(a)

        let np = item(L("Не спрашивать пароль", "Don't ask for password"), #selector(toggleSudoers))
        np.state = FileManager.default.fileExists(atPath: kSudoers) ? .on : .off
        menu.addItem(np)

        let l = item(L("Запускать при входе в систему", "Open at login"), #selector(toggleLogin))
        l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(l)

        // Язык / Language
        let langItem = NSMenuItem(title: L("Язык: ", "Language: ") + (Lang.setting == "auto" ? L("как в системе", "system") : (Lang.isRu ? "Русский" : "English")), action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for (code, title) in [("auto", L("Как в системе", "System default")), ("ru", "Русский"), ("en", "English")] {
            let li = item(title, #selector(setLanguage(_:)), code)
            li.state = Lang.setting == code ? .on : .off
            langMenu.addItem(li)
        }
        langItem.submenu = langMenu
        menu.addItem(langItem)

        menu.addItem(item(L("Как это работает", "How it works"), #selector(showWelcomeClicked)))
        menu.addItem(item(L("Проверить компоненты", "Check components"), #selector(componentsClicked)))
        menu.addItem(.separator())

        menu.addItem(item(L("Реклама: Агентство Добрых Дел - dobroe.agency", "Ad: Dobroe Agency - marketing, dobroe.agency"), #selector(openAgency)))
        menu.addItem(item(L("Сказать спасибо ❤️", "Say thanks ❤️"), #selector(openThanks)))
        menu.addItem(item(L("Разработано produmano.kg", "Made by produmano.kg"), #selector(openDev)))
        menu.addItem(.separator())
        menu.addItem(item(L("Выход", "Quit"), #selector(quit), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ sel: Selector, _ obj: Any? = nil, indent: Int = 0, keyEquivalent: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: keyEquivalent)
        i.target = self
        i.representedObject = obj
        i.indentationLevel = indent
        return i
    }

    @objc private func enableClicked(_ s: NSMenuItem) { if let b = s.representedObject as? String { enableWrite(b) } }
    @objc private func disableClicked(_ s: NSMenuItem) { if let b = s.representedObject as? String { disableWrite(b) } }
    @objc private func ejectClicked(_ s: NSMenuItem) { if let b = s.representedObject as? String { eject(b) } }
    @objc private func openClicked(_ s: NSMenuItem) {
        guard let b = s.representedObject as? String else { return }
        let path = readActive()[b]?.mountPoint ?? volumes[b]?.systemMount
        if let p = path { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
    }

    @objc private func setLanguage(_ s: NSMenuItem) {
        guard let code = s.representedObject as? String else { return }
        Lang.setting = code
        updateIcon()
    }

    @objc private func toggleAuto() {
        autoMode.toggle()
        if autoMode {
            autoTried.removeAll()
            if !FileManager.default.fileExists(atPath: kSudoers) {
                alert(L("Автоматическая запись включена", "Automatic writing is on"),
                      L("Когда вы вставите NTFS-флешку, приложение само включит запись. Сейчас при этом будет появляться запрос пароля. Чтобы его не было, включите в меню «Не спрашивать пароль».",
                        "When you insert an NTFS flash drive, the app will enable writing by itself. A password prompt will appear each time. To avoid it, turn on «Don't ask for password» in the menu."))
            }
            // включить запись на уже вставленных внешних дисках
            for v in volumes.values where !v.isInternal && !isOurs(v.bsd) && v.systemMount != nil {
                autoTried.insert(v.bsd)
                enableWrite(v.bsd, auto: true)
            }
        }
    }

    @objc private func toggleSudoers() {
        let on = FileManager.default.fileExists(atPath: kSudoers)
        guard Helper.installed else { showComponentsAlert(); return }
        queue.async {
            // здесь пароль спрашивается всегда: правило меняет только администратор
            let cmd = Helper.shellQuote(kHelper) + (on ? " sudoers-off" : " sudoers-on")
            let script = "do shell script \"\(cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with prompt \"\(L("NTFS для Mac: изменить запрос пароля.", "NTFS for Mac: change the password setting."))\" with administrator privileges"
            let r = Helper.exec("/usr/bin/osascript", ["-e", script])
            DispatchQueue.main.async {
                if r.status != 0 && !r.err.contains("-128") {
                    self.alert(L("Не получилось", "Something went wrong"), r.err)
                }
            }
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert(L("Не получилось изменить автозапуск", "Could not change Open at login"), error.localizedDescription)
        }
    }

    @objc private func componentsClicked() { showComponentsAlert() }
    @objc private func showWelcomeClicked() { showWelcome() }
    @objc private func openAgency() { NSWorkspace.shared.open(URL(string: kAgencyURL)!) }
    @objc private func openThanks() { NSWorkspace.shared.open(URL(string: kThanksURL)!) }
    @objc private func openDev() { NSWorkspace.shared.open(URL(string: kDevURL)!) }

    @objc private func quit() {
        if !readActive().isEmpty {
            let a = NSAlert()
            a.messageText = L("Запись останется включённой", "Writing will stay enabled")
            a.informativeText = L("Диски с включённой записью продолжат работать и без приложения. Перед тем как вынуть флешку, извлеките её в Finder и подождите пару секунд.", "Disks with writing enabled keep working without the app. Before removing a flash drive, eject it in Finder and wait a couple of seconds.")
            a.addButton(withTitle: L("Выйти", "Quit"))
            a.addButton(withTitle: L("Отмена", "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        NSApp.terminate(nil)
    }

    // MARK: Окна и уведомления

    private func showWelcome() {
        alert(L("NTFS для Mac", "NTFS for Mac"), L("""
              Бесплатная запись на флешки и диски с Windows (NTFS).

              1. Вставьте флешку.
              2. Нажмите на значок диска в строке меню → «Разрешить запись».
              3. Перед тем как вынуть флешку, нажмите «Извлечь».

              Внутри открытые ntfs-3g и fuse-t, без драйвера ядра и без отключения защиты macOS. Если Windows на диске не завершила работу до конца, приложение не будет писать на него, чтобы не повредить файлы.

              Реклама: Агентство Добрых Дел - маркетинг, сайты, реклама. dobroe.agency
              """, """
              Free writing to Windows (NTFS) flash drives and disks.

              1. Insert the flash drive.
              2. Click the disk icon in the menu bar → «Enable writing».
              3. Before removing the drive, click «Eject».

              Powered by open-source ntfs-3g and fuse-t, with no kernel extension and no weakening of macOS security. If Windows did not shut down completely on the disk, the app will not write to it, to protect your files.

              Ad: Dobroe Agency - marketing, websites, advertising. dobroe.agency
              """))
    }

    private func showComponentsAlert() {
        let fm = FileManager.default
        func mark(_ ok: Bool) -> String { ok ? "✅" : "❌" }
        let fuse = fm.fileExists(atPath: kFuseT)
        let ntfs = fm.isExecutableFile(atPath: kNTFS3G)
        let helper = fm.isExecutableFile(atPath: kHelper)
        let text = """
        \(mark(fuse)) fuse-t
        \(mark(ntfs)) ntfs-3g
        \(mark(helper)) \(L("служебный помощник", "helper"))
        \(mark(fm.fileExists(atPath: kSudoers))) \(L("запись без пароля (необязательно)", "no password prompt (optional)"))

        \(fuse && ntfs && helper ? L("Всё на месте.", "Everything is installed.") : L("Чтобы установить недостающее, выполните в Терминале команду установки из описания на GitHub.", "To install what is missing, run the install command from the GitHub page in Terminal."))
        """
        let a = NSAlert()
        a.messageText = L("Компоненты", "Components")
        a.informativeText = text
        a.addButton(withTitle: "OK")
        if !(fuse && ntfs && helper) { a.addButton(withTitle: L("Открыть инструкцию", "Open instructions")) }
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(URL(string: kRepoURL)!) }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}

@main
struct NTFSForMacApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
