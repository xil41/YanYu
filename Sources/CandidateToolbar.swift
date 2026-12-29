import AppKit

enum CandidateTool { case microphone, assist, settings }

// A borderless, image-only system button frequently draws the very same
// symbol while the neighbouring text changes. Keep at most its last raster,
// at the destination pixel scale. Leave all interaction to the native cell.
@MainActor final class CandidateSymbolButton: NSButton {
    private struct Stamp {
        let symbol: NSImage
        let appearance: NSAppearance
        let tint: NSColor?
        let enabled: Bool
        let main: Bool
        let active: Bool
        let scale: CGFloat
        let rect: NSRect
        let raster: CGImage
    }
    private var saved: Stamp?

    override func viewDidChangeEffectiveAppearance() {
        saved=nil
        super.viewDidChangeEffectiveAppearance()
    }
    override func viewDidChangeBackingProperties() {
        saved=nil
        super.viewDidChangeBackingProperties()
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let icon=image, let target=NSGraphicsContext.current?.cgContext,
              !isBordered, imagePosition == .imageOnly, state == .off,
              cell?.isHighlighted == false, window?.firstResponder !== self,
              contentTintColor == NSColor.secondaryLabelColor,
              !inLiveResize, !bounds.isEmpty, bounds.width<=32, bounds.height<=32
        else { super.draw(dirtyRect);return }
        let transform=target.ctm, scale=transform.a
        let pixels=bounds.applying(transform)
        guard (scale==1 || scale==2), abs(transform.d)==scale,
              transform.b==0,transform.c==0, pixels.integral==pixels else {
            super.draw(dirtyRect);return
        }
        let main=window?.isMainWindow == true,active=NSApp.isActive
        let raster:CGImage
        if let old=saved, old.symbol===icon, old.appearance===effectiveAppearance,
           old.enabled==isEnabled, old.main==main, old.active==active,
           old.scale==transform.d, old.rect==bounds, old.tint==contentTintColor {
            raster=old.raster
        } else {
            guard let space=target.colorSpace,space.model == .rgb,
                  let surface=CGContext(data:nil,width:Int(pixels.width),height:Int(pixels.height),
                    bitsPerComponent:8,bytesPerRow:0,space:space,
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            else {super.draw(dirtyRect);return}
            // Preserve both AppKit's flipped flag and the caller's CTM.
            surface.translateBy(x:-pixels.minX,y:-pixels.minY)
            surface.concatenate(transform)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=NSGraphicsContext(cgContext:surface,flipped:isFlipped)
            super.draw(bounds)
            NSGraphicsContext.restoreGraphicsState()
            guard let rendered=surface.makeImage() else {super.draw(dirtyRect);return}
            raster=rendered
            saved=Stamp(symbol:icon,appearance:effectiveAppearance,tint:contentTintColor,enabled:isEnabled,
                        main:main,active:active,scale:transform.d,rect:bounds,raster:raster)
        }
        target.saveGState()
        target.concatenate(transform.inverted())
        target.draw(raster,in:pixels)
        target.restoreGState()
    }
}

// One strip per shared IMK panel. Only the active request gets an animation.
@MainActor final class CandidateToolbar: NSView {
    enum Mic { case idle, recording, busy, retry, limit }
    static let width: CGFloat = 78
    let microphone = CandidateSymbolButton(), assist = CandidateSymbolButton(), settings = CandidateSymbolButton()
    private var micState:Mic?
    private var busy:Bool?
    weak var session: Session?
    override var isFlipped:Bool { true }

    init() {
        super.init(frame:NSRect(x:0,y:0,width:Self.width,height:30))
        let divider=NSBox()
        divider.boxType = .separator
        divider.frame=NSRect(x:2,y:6,width:1,height:18)
        addSubview(divider)
        for (i,b) in [microphone,assist,settings].enumerated() {
            b.frame=NSRect(x:6+i*24,y:1,width:24,height:28)
            b.setButtonType(.momentaryPushIn)
            b.setAccessibilityElement(true)
            b.setAccessibilityRole(.button)
            b.refusesFirstResponder=true
            b.target=self
            b.action = #selector(run(_:))
            addSubview(b)
        }
        glyph(settings,name:"ellipsis.circle",help:"砚语设置",pt:12)
        update(mic:.idle,thinking:false)
    }
    required init?(coder:NSCoder) { fatalError() }
    @objc private func run(_ sender:NSButton) {
        guard !isHidden, let session else { return }
        session.onTool?(sender === microphone ? .microphone : sender === assist ? .assist : .settings)
    }
    func clear() {
        session=nil
        update(mic:.idle,thinking:false)
        isHidden=true
    }
    static func micState(for voice:SpeechSession)->Mic {
        voice.atLimit ? .limit : voice.isRecording ? .recording
            : voice.isBusy ? .busy : voice.canRetry ? .retry : .idle
    }
    func reflect(_ s:Session) {
        session=s
        let voice=s.speech
        update(mic:Self.micState(for:voice),thinking:s.thinking)
        let locked = voice.isBusy || voice.canRetry || s.hasCommandChoice
        if settings.isEnabled == locked { settings.isEnabled = !locked }
        let canAssist = !locked && !s.buffer.isEmpty && !s.thinking
        if assist.isEnabled != canAssist { assist.isEnabled=canAssist }
    }
    func update(mic:Mic,thinking:Bool) {
        if mic != micState {
            micState=mic
            switch mic {
            case .idle: glyph(microphone,name:"mic",help:"开始听写  ⌃J（空闲时）",pt:13)
            case .recording:
                glyph(microphone,name:"stop.circle.fill",help:"停止录音并校对  空格 / ⌃⇧V",pt:15)
                microphone.contentTintColor = .systemRed
            case .busy: glyph(microphone,name:"hourglass",help:"正在准备或校对语音",pt:12)
            case .retry: glyph(microphone,name:"arrow.clockwise",help:"重试转写，可能再次计费",pt:12)
            case .limit: glyph(microphone,name:"arrow.up.circle",help:"已停录，上传整段校对",pt:14)
            }
            microphone.isEnabled = mic != .busy
        }
        guard busy != thinking else {return}
        busy=thinking
        glyph(assist,name:"sparkles",help:thinking ? "GPT 正在处理" : "GPT 整句转换或深度整理  ⌃J",pt:13)
        (assist.cell as? NSButtonCell)?.imageDimsWhenDisabled = !thinking
        if thinking {
            assist.contentTintColor = .controlAccentColor
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                assist.wantsLayer=true
                let pulse=CABasicAnimation(keyPath:"opacity")
                pulse.fromValue=1; pulse.toValue=0.55; pulse.duration=0.64
                pulse.autoreverses=true; pulse.repeatCount = .infinity
                pulse.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
                assist.layer?.add(pulse,forKey:"request")
            }
        } else { assist.layer?.removeAnimation(forKey:"request") }
    }
}
