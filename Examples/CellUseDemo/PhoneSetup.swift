import DeviceHubMedia
import SwiftUI
import DeviceHubClient
import DeviceHubCore
import NetworkExtension
import UIKit

struct PhoneSetup: View {
    @Bindable var model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("glide.connectedOnce") private var returning = false
    @State private var stage: Stage = .welcome
    @State private var work: Task<Void,Never>?
    @State private var issue = ""
    @State private var openSettings = false
    @State private var retryPair = false
    @State private var tools = false

    enum Stage {
        case welcome, starting, pair, pairing, choose, finding, ready, failed
        var progress: Int {
            switch self {
            case .welcome, .starting: 1
            case .pair, .pairing: 2
            default: 3
            }
        }
    }

    private var busy: Bool { [.starting,.pairing,.finding].contains(stage) }
    private var title: String {
        switch stage {
        case .welcome: returning ? "Переподключите iPhone" : "Разрешите Skydive управление"
        case .starting: "Настраиваем Skydive"
        case .pair: "Сопряжение с iPhone"
        case .pairing: model.pairingCode != nil ? "Ваш код сопряжения" : "Подготовка кода"
        case .choose: "Какой у вас iPhone?"
        case .finding: "Проверяем ваш iPhone"
        case .ready: "Всё готово"
        case .failed: "Попробуем снова"
        }
    }
    private var detail: String {
        switch stage {
        case .welcome: return returning ? "Skydive использует сохранённое сопряжение. Оставьте iPhone разблокированным и Wi-Fi включённым." : "Skydive нужен локальный доступ к экрану и касаниям. Вы сами решаете, когда передавать экран в OpenAI."
        case .starting: return "Разрешите запросы iOS. Возможно, потребуется код-пароль iPhone."
        case .pair: return "Нужно ненадолго открыть настройки. Сначала прочтите шаги."
        case .pairing:
            return model.pairingCode == nil ? "Оставайтесь здесь, пока не появится шестизначный код." : "Запомните цифры перед переходом в настройки. Вводите их только на этом iPhone."
        case .choose: return "Выберите только iPhone, который держите в руках."
        case .finding: return "Не выключайте Wi-Fi и держите телефон вертикально. Skydive проверяет экран и касания."
        case .ready: return "Ваш iPhone подключён. Экран начнёт передаваться OpenAI только после запуска сеанса."
        case .failed: return issue
        }
    }
    private var symbol: String {
        switch stage {
        case .welcome, .starting: "lock.shield.fill"
        case .pair, .pairing: "gearshape.fill"
        case .ready: "checkmark"
        case .failed: "arrow.clockwise"
        default: "iphone"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing:20) {
                if stage != .ready && stage != .failed && !returning {
                    HStack(spacing:6) {
                        ForEach(1...3,id:\.self) { i in
                            Capsule().fill(i <= stage.progress ? Color.blue : Color.blue.opacity(0.14)).frame(height:5)
                        }
                    }.frame(width:116).accessibilityLabel("Шаг \(stage.progress) из 3")
                }
                Image(systemName:symbol).font(.system(size:36,weight:.medium))
                    .foregroundStyle(.white).frame(width:86,height:86)
                    .background(LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                    .shadow(color:.blue.opacity(0.2),radius:14,y:7).accessibilityHidden(true)
                VStack(spacing:10) {
                    Text(title).font(.title.bold()).tracking(-0.6).accessibilityAddTraits(.isHeader)
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.multilineTextAlignment(.center)
                if busy && !(stage == .pairing && model.pairingCode != nil) { ProgressView().accessibilityLabel(title) }
                instructions
            }.padding(.horizontal,24).padding(.vertical,20).frame(maxWidth:.infinity)
        }
        .background(LinearGradient(colors:[Color(red:0.9,green:0.95,blue:1),.white],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .safeAreaInset(edge:.bottom) {
            if !busy && stage != .choose {
                VStack(spacing:12) { buttons }.frame(maxWidth:.infinity)
                    .padding(.horizontal,24).padding(.vertical,12)
            }
        }
        .navigationTitle("Настройка телефона").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {
                Button(busy || stage == .choose ? "Отмена" : "Закрыть") {
                    if busy || stage == .choose { disconnect() }
                    dismiss()
                }
            }
            if !busy && (model.hasSession || !model.devices.isEmpty || model.localConnection.status == .connected) {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        if model.hasSession || model.agentRun != nil {
                            Button("Другие инструменты",systemImage:"slider.horizontal.3") { tools = true }
                        }
                        if model.hasSession || model.localConnection.status == .connected {
                            Button("Отключить",systemImage:"power",role:.destructive) { disconnect() }
                        }
                        if !model.devices.isEmpty {
                            Button("Повторить сопряжение",systemImage:"arrow.clockwise") { begin(forcePair:true) }
                        }
                    } label: { Image(systemName:"ellipsis.circle") }.accessibilityLabel("Дополнительно")
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear {
            if model.phoneReady { stage = .ready }
            else if model.localConnection.status == .connected && model.initialized && !model.hasSession {
                if model.devices.isEmpty { stage = .pair }
                else if model.devices.count > 1 || (UserDefaults.standard.string(forKey:"glide.lastPhone").map { saved in
                    !model.devices.contains { $0.id.rawValue == saved }
                } ?? false) { stage = .choose }
            }
            else if model.agentRun != nil { tools = true }
        }
        .onChange(of:model.phoneReady) { _, ready in
            if stage == .ready && !ready && !tools { stage = .welcome }
        }
        .sheet(isPresented:$tools,onDismiss:{ stage = model.phoneReady ? .ready : .welcome }) {
            NavigationStack {
                ScrollView { GlidePanel(model:model).padding() }
                    .navigationTitle("Другие инструменты").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Готово") { tools = false } }
            }
        }
    }

    @ViewBuilder private var instructions: some View {
        switch stage {
        case .welcome, .starting:
            VStack(spacing:18) {
                item("network","Локальная сеть","Нажмите «Разрешить», чтобы Skydive нашёл этот iPhone.")
                item("shield","Конфигурация VPN","Нажмите «Разрешить» для подключения Skydive к телефону. Другой активный VPN может отключиться. Обычный интернет-трафик не передаётся через Skydive.")
            }.card()
        case .pair, .pairing:
            if let code = model.pairingCode, stage == .pairing {
                Text(code).font(.system(size:40,weight:.bold,design:.monospaced))
                    .tracking(4).minimumScaleFactor(0.65).lineLimit(1)
                    .foregroundStyle(.blue).privacySensitive().card()
            }
            VStack(spacing:18) {
                item("1.circle.fill","Откройте настройки","Перейдите в «Конфиденциальность и безопасность» → «Режим разработчика».")
                item("2.circle.fill","Нажмите «Сопряжение со Skydive»","При запросе сначала введите код-пароль iPhone.")
                item("3.circle.fill","Введите шестизначный код Skydive","После сопряжения вернитесь в Skydive. Если забыли код, вернитесь сюда и посмотрите его.")
            }.card()
            if stage == .pairing && model.pairingCode != nil {
                Button("Начать сопряжение заново") {
                    work?.cancel()
                    stage = .starting
                    work = Task {
                        await model.stop()
                        guard !Task.isCancelled else { return }
                        pair()
                    }
                }.buttonStyle(.bordered)
            }
        case .choose:
            ForEach(model.devices) { device in
                Button(device.name) { work = Task { await find(device) } }.buttonStyle(.bordered)
            }
        case .ready:
            VStack(spacing:16) {
                item("checkmark.circle.fill","Экран подключён","Skydive видит экран этого iPhone локально.")
                item("hand.tap.fill","Управление касаниями готово","Вернитесь в Skydive во время сеанса, чтобы остановить его.")
            }.card()
        default: EmptyView()
        }
    }

    private func item(_ icon:String,_ name:String,_ body:String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:icon).font(.title3).foregroundStyle(.blue).frame(width:26)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.headline)
                Text(body).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private var buttons: some View {
        switch stage {
        case .welcome: primary(returning ? "Переподключить" : "Продолжить") { begin() }
        case .pair: primary("Начать сопряжение") { pair() }
        case .ready: primary("Готово") { dismiss() }
        case .failed:
            if openSettings { Button("Открыть настройки Skydive") { UIApplication.shared.open(URL(string:UIApplication.openSettingsURLString)!) } }
            primary(retryPair ? "Повторить сопряжение" : "Повторить") { begin(forcePair:retryPair) }
        default: EmptyView()
        }
    }

    private func primary(_ text:String, action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Text(text).font(.headline).frame(maxWidth:.infinity,minHeight:56)
                .foregroundStyle(.white).background(Color(red:0.14,green:0.35,blue:0.88),in:RoundedRectangle(cornerRadius:20))
        }.disabled(model.closing)
    }

    private func disconnect() {
        work?.cancel()
        model.localConnection.disconnect()
        stage = .welcome
        work = Task { await model.stop() }
    }

    private func begin(forcePair:Bool = false) {
        stage = .starting
        openSettings = false
        retryPair = false
        work = Task {
            if model.hasSession || model.agentRun != nil || model.initialized { await model.stop() }
            guard !Task.isCancelled else { return }
            do { try await model.localConnection.connect(displayName:"Skydive") }
            catch {
                if !Task.isCancelled { fail("Разрешите Skydive добавить конфигурацию VPN. Если другой VPN активен, сначала приостановите его.") }
                return
            }
            guard !Task.isCancelled else { return }
            await model.prepare()
            guard !Task.isCancelled else { return }
            guard model.initialized else { fail("Включите Wi-Fi и разрешите локальную сеть в настройках Skydive.",settings:true); return }
            model.startDiscovery()
            if forcePair || model.devices.isEmpty { stage = .pair }
            else if model.devices.count == 1 { await find(model.devices[0]) }
            else { stage = .choose }
        }
    }

    private func pair() {
        stage = .pairing
        guard model.canStart else { fail("Подождите немного и повторите попытку.",pair:true); return }
        model.startPairing()
        work = Task {
            let start = Date()
            while model.pairing {
                let limit: TimeInterval = model.pairingCode == nil ? 20 : 120
                if Date().timeIntervalSince(start) > limit && !model.pairedNow {
                    await model.stop()
                    guard !Task.isCancelled else { return }
                    fail("Время сопряжения истекло. Включите Wi-Fi и начните заново для получения нового кода.",pair:true)
                    return
                }
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard model.pairedNow, let selected = model.justPairedDevice else {
                explain("Сопряжение не завершилось. Начните заново, выберите Skydive в режиме разработчика и сразу введите новый код.",pair:true)
                return
            }
            await find(selected)
        }
    }

    private func find(_ selected: DeviceSummary) async {
        stage = .finding
        while model.backgrounded {
            do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
        }
        do {
            try await model.waitForPhone(selected)
            returning = true
            stage = .ready
            return
        } catch {
            guard !Task.isCancelled else { return }
        }
        if model.hasSession || model.connecting { await model.stop() }
        guard !Task.isCancelled else { return }
        explain("Не удалось подключить iPhone. Оставьте Wi-Fi включённым, разблокируйте телефон и проверьте разрешение локальной сети.",settings:true)
    }

    private func fail(_ text:String,settings:Bool = false,pair:Bool = false) {
        issue = text; openSettings = settings; retryPair = pair; stage = .failed
    }

    private func explain(_ fallback:String,settings:Bool = false,pair:Bool = false) {
        switch model.lastFailure {
        case .localNetworkDenied: fail("Разрешите Skydive доступ к локальной сети, затем вернитесь и повторите попытку.",settings:true)
        case .developerModeDisabled: fail("Откройте «Настройки» → «Конфиденциальность и безопасность» → «Режим разработчика». Включите его и следуйте инструкциям перезагрузки.")
        case .deviceLocked: fail("Разблокируйте iPhone и повторите попытку.")
        case .deviceBusy: fail("Завершите другой сеанс управления телефоном и повторите попытку.")
        case .developerImageUnavailable,.developerImageIncompatible:
            fail("Однократно подключите iPhone к Xcode на Mac для подготовки к управлению, затем повторите попытку.")
        case .needsPairing,.pairingTimedOut,.pairingRejected,.incorrectPairingCode,.corruptPairingRecord,.peerAuthenticationFailed:
            fail("Начните сопряжение заново. Выберите Skydive в режиме разработчика и введите последний код.",pair:true)
        case .decoderFailed,.mediaStalled: fail("Держите iPhone вертикально, разблокируйте его и повторите попытку.")
        default: fail(fallback,settings:settings,pair:pair)
        }
    }
}

private extension View {
    func card() -> some View {
        padding(20).frame(maxWidth:.infinity).background(.white,in:RoundedRectangle(cornerRadius:24))
            .shadow(color:.blue.opacity(0.07),radius:16,y:6)
    }
}
