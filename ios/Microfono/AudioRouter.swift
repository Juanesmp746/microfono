import AVFoundation
import AudioToolbox

/// Toma el canal izquierdo del micrófono y lo reproduce solo en un auricular.
/// Usa RemoteIO directamente: entrada y salida en el mismo ciclo de audio (latencia mínima).
final class AudioRouter: ObservableObject {
    @Published var running = false
    @Published var status = "Conecta audífonos y toca Iniciar."
    @Published var level: Float = 0
    @Published var gain: Float = 1.5 { didSet { gainRT = gain } }
    @Published var toRight = true { didSet { toRightRT = toRight } }

    // Valores leídos en el hilo de audio
    fileprivate var gainRT: Float = 1.5
    fileprivate var toRightRT = true
    fileprivate var peakRT: Float = 0
    fileprivate var unit: AudioUnit?
    private var meterTimer: Timer?
    private var stereoMic = false
    private var wasInterrupted = false

    init() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(routeChanged),
            name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(interrupted),
            name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(mediaReset),
            name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    func toggle() { running ? stop() : requestAndStart() }

    private func requestAndStart() {
        AVAudioSession.sharedInstance().requestRecordPermission { ok in
            DispatchQueue.main.async {
                if ok { self.start() }
                else { self.status = "Permite el micrófono en Ajustes → Micrófono." }
            }
        }
    }

    private func start() {
        let s = AVAudioSession.sharedInstance()
        do {
            // A2DP: el sonido sale por AirPods/Bluetooth y se graba con el micrófono del iPhone.
            // mixWithOthers: otras apps con audio no lo detienen.
            try s.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .mixWithOthers])
            try s.setPreferredSampleRate(48_000)
            try s.setPreferredIOBufferDuration(0.002)   // ~96 muestras: lo mínimo que iOS acepte
            try s.setActive(true)
        } catch { status = "Error de audio: \(error.localizedDescription)"; return }
        stereoMic = preferStereoBuiltInMic(s)

        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_RemoteIO, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else { status = "RemoteIO no disponible"; return }
        var newUnit: AudioUnit?
        guard AudioComponentInstanceNew(comp, &newUnit) == noErr, let au = newUnit else {
            status = "No se pudo crear la unidad de audio"; return
        }

        var one: UInt32 = 1
        AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1,
                             &one, UInt32(MemoryLayout<UInt32>.size))

        var fmt = AudioStreamBasicDescription(mSampleRate: s.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let fsz = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, fsz)
        AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &fmt, fsz)

        var cb = AURenderCallbackStruct(inputProc: renderCallback,
                                        inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                             &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size))

        unit = au
        guard AudioUnitInitialize(au) == noErr, AudioOutputUnitStart(au) == noErr else {
            status = "No se pudo iniciar el audio"; teardown(); return
        }

        running = true
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.level = self.peakRT
            self.peakRT = 0
        }
        updateStatus()
    }

    func stop() {
        teardown()
        running = false
        level = 0
        wasInterrupted = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = "Detenido."
    }

    private func teardown() {
        meterTimer?.invalidate(); meterTimer = nil
        if let au = unit {
            AudioOutputUnitStop(au)
            AudioUnitUninitialize(au)
            AudioComponentInstanceDispose(au)
        }
        unit = nil
    }

    /// Activa el patrón estéreo del micrófono interno (iPhone XS y posteriores) para que exista canal izquierdo.
    private func preferStereoBuiltInMic(_ s: AVAudioSession) -> Bool {
        guard let mic = s.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return false }
        try? s.setPreferredInput(mic)
        guard let ds = mic.dataSources?.first(where: { $0.supportedPolarPatterns?.contains(.stereo) == true })
        else { return false }
        do {
            try ds.setPreferredPolarPattern(.stereo)
            try mic.setPreferredDataSource(ds)
            try s.setPreferredInputOrientation(.portrait)
            return true
        } catch { return false }
    }

    /// Llamadas, Siri o alarmas pausan el audio; al terminar, se reanuda solo.
    @objc private func interrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        DispatchQueue.main.async {
            switch type {
            case .began:
                guard self.running else { return }
                self.wasInterrupted = true
                self.status = "En pausa (llamada u otra interrupción)…"
            case .ended:
                guard self.wasInterrupted, let au = self.unit else { return }
                self.wasInterrupted = false
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    AudioOutputUnitStart(au)
                    self.updateStatus()
                } catch {
                    self.status = "No se pudo reanudar: abre la app y toca Iniciar."
                }
            @unknown default: break
            }
        }
    }

    /// Si iOS reinicia sus servicios de audio, se vuelve a montar todo.
    @objc private func mediaReset(_ n: Notification) {
        DispatchQueue.main.async {
            guard self.running else { return }
            self.teardown()
            self.running = false
            self.start()
        }
    }

    @objc private func routeChanged(_ n: Notification) {
        DispatchQueue.main.async {
            guard self.running else { return }
            // Si se desconectan los audífonos, parar para evitar acople
            if let reason = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                self.stop()
                self.status = "Audífonos desconectados: detenido."
                return
            }
            self.updateStatus()
        }
    }

    private func updateStatus() {
        let s = AVAudioSession.sharedInstance()
        let out = s.currentRoute.outputs.first?.portName ?? "?"
        let ms = Int(((s.inputLatency + s.outputLatency + 2 * s.ioBufferDuration) * 1000).rounded())
        status = "Activo · salida: \(out) · retraso ≈ \(ms) ms · micrófono \(stereoMic ? "estéreo (izquierdo)" : "mono")"
    }
}

/// Hilo de audio: lee el micrófono (bus 1), toma el canal izquierdo y lo escribe en un solo lado.
private let renderCallback: AURenderCallback = { refCon, flags, timeStamp, _, frames, ioData in
    let router = Unmanaged<AudioRouter>.fromOpaque(refCon).takeUnretainedValue()
    guard let au = router.unit, let ioData else { return noErr }
    let abl = UnsafeMutableAudioBufferListPointer(ioData)
    let err = AudioUnitRender(au, flags, timeStamp, 1, frames, ioData)
    guard err == noErr, abl.count >= 2,
          let l = abl[0].mData?.assumingMemoryBound(to: Float.self),
          let r = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
        for b in abl { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
        return noErr
    }
    let g = router.gainRT
    let right = router.toRightRT
    var peak: Float = 0
    for i in 0..<Int(frames) {
        let s = max(-1, min(1, l[i] * g))      // canal izquierdo del micrófono
        peak = max(peak, abs(s))
        if right { r[i] = s; l[i] = 0 } else { l[i] = s; r[i] = 0 }
    }
    router.peakRT = max(router.peakRT, peak)
    return noErr
}
