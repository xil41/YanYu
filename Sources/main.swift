import AppKit
import InputMethodKit

MainActor.assumeIsolated {
#if OFFLINE_CHECKS
if CommandLine.arguments.contains("--extended") {
    runExtended()
} else if CommandLine.arguments.contains("--bench") {
    runBenchmarks()
} else if CommandLine.arguments.contains("--ui-check") {
    _ = NSApplication.shared
    let preview = Preview()
    preview.present(test:true)
    SettingsDialog.checkLayouts()
    runToolbarChecks()
    runLongVoiceViewChecks()
} else {
    for table in ["Pinyin","Words","Initials"] { PinyinTable(table)!.checkSource() }
    runPinyinChecks()
    runPinyinRankingChecks()
    runWholeWordChecks()
    runLocalLanguageChecks()
    runSentenceChecks()
    runCommitContextChecks()
    runKeyboardEfficiencyChecks()
    runAcrossSpaceChecks()
    runPagingChecks()
    runForecastChecks()
    runAbbreviatedPinyinChecks()
    runTypoHistoryChecks()
    runSlipDecoderChecks()
    runCorrectionStoreChecks()
    runCorrectionChecks()
    runCompositionChecks()
    runTextAssistChecks()
    runSemanticWireChecks()
    runLongVoiceChecks()
    runFocusRecoveryChecks()
    voiceOriginChecks()
    backgroundSessionChecks()
    windowDictationChecks()
    continuousWindowChecks()
    runSegmentedAudioChecks()
    // Retain the legacy explicit quick-dictation regression suite.
    Options.shared.longVoice=false
    runSpeechChecks()
    runSpeechSilenceChecks()
    runSpokenConfirmationChecks()
    runHandsFreeChecks()
    runSemanticStopChecks()
    runRealtimeChecks()
    runSummaryChecks()
    runVoiceContextChecks()
    runSpokenEditChecks()
    runDictationChecks()
    runPersonalLexiconChecks()
    runAdaptiveChecks()
    runSessionChecks()
    runSpaceChecks()
    runPredictionChecks()
    print("Offline checks passed")
}
#else
let app = NSApplication.shared
let bundle = Bundle.main
let parent = bundle.bundleURL.deletingLastPathComponent().lastPathComponent
if parent == "Input Methods" {
    guard let connection = bundle.object(forInfoDictionaryKey:"InputMethodConnectionName") as? String,
          let id = bundle.bundleIdentifier, let server = IMKServer(name:connection,bundleIdentifier:id) else {
        fatalError("Unable to initialize the input method server")
    }
    withExtendedLifetime(server) { app.run() }
} else {
    app.setActivationPolicy(.regular)
    installMenu()
    let preview = Preview()
    preview.present()
    withExtendedLifetime(preview) { app.run() }
}
#endif
}
