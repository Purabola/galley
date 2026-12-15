import SwiftUI
import AsciiCore

/// The Animals and Scene sections of the settings form, for the selected V2 scene.
/// Every change writes straight into `model.settings.wild[sceneID]`, so the live
/// preview follows at once; `GalleyModel` debounces the saves.
struct WildOptionsView: View {
    @ObservedObject var model: GalleyModel
    let sceneID: String
    let kind: SceneKind

    @StateObject private var noticeBox = OptionsNotice()

    @ViewBuilder
    var body: some View {
        SectionHead("ANIMALS")
        animalsSection
        SectionHead("SCENE")
        sceneSection
    }

    // MARK: - Animals

    @ViewBuilder
    private var animalsSection: some View {
        let list = Creatures.all.map { $0.species }
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose which animals live in this scene. Changes apply and save as you make them.")
                .font(mono(9))
                .foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

            if list.isEmpty {
                Text("No animals are available in this build.")
                    .font(mono(10))
                    .foregroundStyle(Ink.muted)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            } else {
                ForEach(list, id: \.key) { species in
                    Rectangle()
                        .fill(Ink.hairline)
                        .frame(height: 1)
                    speciesGroup(species)
                }
            }
        }
    }

    @ViewBuilder
    private func speciesGroup(_ species: Species) -> some View {
        let sp = speciesOptions(species.key)
        let on = sp.on ?? species.defaults(in: kind).on ?? false
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(
                get: { self.onValue(species) },
                set: { value in self.setSpecies(species.key) { $0.on = value } }
            )) {
                Text(species.title)
                    .font(mono(11, .medium))
                    .foregroundStyle(Ink.text)
                    .lineLimit(1)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Ink.amber)
            .accessibilityLabel(species.title)
            .help(species.about)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            if on {
                VStack(alignment: .leading, spacing: 12) {
                    countControl(species, sp)
                    sizeControl(species, sp)
                    if countValue(species, sp) > 1 {
                        spreadControl(species, sp)
                    }
                    ForEach(species.knobs.filter { !$0.tool }, id: \.key) { knob in
                        knobControl(species, knob: knob, sp)
                    }
                }
                .padding(.leading, 30)
                .padding(.trailing, 20)
                .padding(.top, 2)
                .padding(.bottom, 14)
            }
        }
    }

    private func countControl(_ species: Species, _ sp: SpeciesOptions) -> some View {
        let top = max(1, min(species.most, 9))
        let binding = Binding<Int>(
            get: { self.countValue(species, self.speciesOptions(species.key)) },
            set: { newValue in
                let clamped = min(max(newValue, 1), top)
                self.setSpecies(species.key) { $0.count = clamped }
            }
        )
        return HStack(spacing: 8) {
            Text("How many")
                .font(mono(10))
                .foregroundStyle(Ink.text.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 4)
            ValueText(text: "\(countValue(species, sp))")
            Stepper("How many", value: binding, in: 1...top)
                .labelsHidden()
                .controlSize(.small)
        }
        .help("How many are in the scene, from 1 to \(top).")
    }

    private func sizeControl(_ species: Species, _ sp: SpeciesOptions) -> some View {
        let low = Double(SceneOptions.sizes.lowerBound)
        let high = Double(SceneOptions.sizes.upperBound)
        let binding = Binding<Double>(
            get: { Double(self.sizeValue(self.speciesOptions(species.key))) },
            set: { newValue in
                let v = Float(snap(newValue, low...high, step: 0.01))
                self.setSpecies(species.key) { $0.size = v }
            }
        )
        return sliderRow(
            title: "Size",
            valueText: signedPercent(sizeValue(sp)),
            binding: binding,
            range: low...high,
            step: 0.01,
            help: "How large against the scene's own size: -95% to +200%."
        )
    }

    private func spreadControl(_ species: Species, _ sp: SpeciesOptions) -> some View {
        let low = Double(SceneOptions.spreads.lowerBound)
        let high = Double(SceneOptions.spreads.upperBound)
        let binding = Binding<Double>(
            get: { Double(self.spreadValue(species, self.speciesOptions(species.key))) },
            set: { newValue in
                let v = Float(snap(newValue, low...high, step: 0.01))
                self.setSpecies(species.key) { $0.spread = v }
            }
        )
        return sliderRow(
            title: "Spread",
            valueText: plainPercent(spreadValue(species, sp)),
            binding: binding,
            range: low...high,
            step: 0.01,
            help: "With more than one, how far apart they are in size and knobs: 0% alike, 50% the most."
        )
    }

    @ViewBuilder
    private func knobControl(_ species: Species, knob: Species.Knob, _ sp: SpeciesOptions) -> some View {
        switch knob.kind {
        case .amount(let range):
            let low = Double(range.lowerBound)
            let high = Double(range.upperBound)
            let step = Double(knob.step ?? 0.01)
            let binding = Binding<Double>(
                get: { Double(self.knobValue(knob, self.speciesOptions(species.key))) },
                set: { newValue in
                    let v = Float(snap(newValue, low...high, step: step))
                    self.setSpecies(species.key) { $0.knobs[knob.key] = v }
                }
            )
            sliderRow(
                title: knob.title,
                valueText: signedPercent(knobValue(knob, sp)),
                binding: binding,
                range: low...high,
                step: step,
                help: knob.about
            )
        case .level(let range, _):
            let low = Double(range.lowerBound)
            let high = Double(range.upperBound)
            let step = Double(knob.step ?? 0.01)
            let binding = Binding<Double>(
                get: { Double(self.knobValue(knob, self.speciesOptions(species.key))) },
                set: { newValue in
                    let v = Float(snap(newValue, low...high, step: step))
                    self.setSpecies(species.key) { $0.knobs[knob.key] = v }
                }
            )
            sliderRow(
                title: knob.title,
                valueText: numberText(self.knobValue(knob, sp), step: knob.step ?? 0.01),
                binding: binding,
                range: low...high,
                step: step,
                help: knob.about
            )
        case .choice(let words):
            choiceRow(species, knob: knob, words: words, sp)
        }
    }

    private func choiceRow(_ species: Species, knob: Species.Knob, words: [String], _ sp: SpeciesOptions) -> some View {
        let binding = Binding<String>(
            get: { self.choiceValue(knob, self.speciesOptions(species.key), words: words) },
            set: { newValue in
                guard words.contains(newValue) else { return }
                self.setSpecies(species.key) { $0.choices[knob.key] = newValue }
            }
        )
        return HStack(spacing: 8) {
            Text(knob.title)
                .font(mono(10))
                .foregroundStyle(Ink.text.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 4)
            Picker(knob.title, selection: binding) {
                ForEach(words, id: \.self) { word in
                    Text(word).font(mono(10)).tag(word)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 140, alignment: .trailing)
            .accessibilityLabel(knob.title)
        }
        .help(knob.about)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        help: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(mono(10))
                    .foregroundStyle(Ink.text.opacity(0.72))
                    .lineLimit(1)
                Spacer(minLength: 4)
                ValueText(text: valueText)
            }
            Slider(value: binding, in: range, step: step)
                .tint(Ink.amber)
                .controlSize(.small)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
        .help(help)
    }

    // MARK: - Scene

    private var sceneSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            driftControl
            HStack(spacing: 8) {
                Button("Start over") { startOver() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(mono(10, .medium))
                    .help("Gives this scene a new random seed and starts it from the beginning.")
                Button("Reset to defaults") { resetToDefaults() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(mono(10))
                    .help("Removes every option set for this scene.")
            }
            if let notice = noticeBox.text {
                Text(notice)
                    .font(mono(10))
                    .foregroundStyle(Ink.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Ink.raised)
                    .overlay(Rectangle().stroke(Ink.hairline, lineWidth: 1))
                    .accessibilityLabel(notice)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
    }

    private var driftControl: some View {
        let total = driftMaxIndex
        let index = driftIndex(driftValue)
        let value = driftValue
        let text = index == 0 ? "Off" : String(format: "%.1f chars", Double(value))
        let binding = Binding<Double>(
            get: { Double(self.driftIndex(self.driftValue)) },
            set: { raw in
                let i = min(max(Int(raw.rounded()), 0), total)
                let v: Float = i == 0 ? 0 : Float(((0.5 + Double(i - 1) * 0.1) * 10).rounded() / 10)
                self.setScene { $0.drift = v }
            }
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("OLED drift")
                    .font(mono(10))
                    .foregroundStyle(Ink.text.opacity(0.72))
                    .lineLimit(1)
                Spacer(minLength: 4)
                ValueText(text: text)
            }
            Slider(value: binding, in: 0...Double(total), step: 1)
                .tint(Ink.amber)
                .controlSize(.small)
                .accessibilityLabel("OLED drift")
                .accessibilityValue(text)
            Text("Moves the view slowly so nothing stays on the same pixels.")
                .font(mono(9))
                .foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help("Moves the view slowly so nothing stays on the same pixels.")
    }

    private func startOver() {
        let current = sceneOptions()
        var next = UInt64.random(in: 1...UInt64.max)
        if next == (current.seed ?? 0x5EED_0001) {
            next = next == UInt64.max ? next - 1 : next + 1
        }
        setScene { $0.seed = next }
        noticeBox.show("Started over: new seed for this scene.")
    }

    private func resetToDefaults() {
        if model.settings.wild.removeValue(forKey: sceneID) != nil {
            noticeBox.show("Reset to defaults: this scene's settings were removed.")
        } else {
            noticeBox.show("Reset to defaults: this scene was already at its defaults.")
        }
    }

    // MARK: - Options read and write

    private var driftValue: Float {
        let d = sceneOptions().drift
        guard d.isFinite, d > 0 else { return 0 }
        return min(max(d, SceneOptions.drifts.lowerBound), SceneOptions.drifts.upperBound)
    }

    /// 0 is Off, then 1...96 are 0.5 to 10.0 characters in steps of 0.1.
    private var driftMaxIndex: Int {
        let steps = (SceneOptions.drifts.upperBound - SceneOptions.drifts.lowerBound) / 0.1
        return Int(steps.rounded()) + 1
    }

    private func driftIndex(_ value: Float) -> Int {
        guard value > 0 else { return 0 }
        let i = 1 + Int(((value - SceneOptions.drifts.lowerBound) / 0.1).rounded())
        return min(max(i, 1), driftMaxIndex)
    }

    private func sceneOptions() -> SceneOptions {
        model.settings.wild[sceneID] ?? SceneOptions()
    }

    private func speciesOptions(_ key: String) -> SpeciesOptions {
        sceneOptions().species[key] ?? SpeciesOptions()
    }

    private func setScene(_ body: (inout SceneOptions) -> Void) {
        var scene = sceneOptions()
        body(&scene)
        model.settings.wild[sceneID] = scene
    }

    private func setSpecies(_ key: String, _ body: (inout SpeciesOptions) -> Void) {
        var scene = sceneOptions()
        var sp = scene.species[key] ?? SpeciesOptions()
        body(&sp)
        scene.species[key] = sp
        model.settings.wild[sceneID] = scene
    }

    private func onValue(_ species: Species) -> Bool {
        let sp = speciesOptions(species.key)
        return sp.on ?? species.defaults(in: kind).on ?? false
    }

    private func countValue(_ species: Species, _ sp: SpeciesOptions) -> Int {
        let fallback = species.defaults(in: kind).count ?? 1
        let top = max(1, min(species.most, 9))
        return min(max(sp.count ?? fallback, 1), top)
    }

    private func sizeValue(_ sp: SpeciesOptions) -> Float {
        let v = sp.size ?? 0
        guard v.isFinite else { return 0 }
        return min(max(v, SceneOptions.sizes.lowerBound), SceneOptions.sizes.upperBound)
    }

    private func spreadValue(_ species: Species, _ sp: SpeciesOptions) -> Float {
        let v = sp.spread ?? species.defaults(in: kind).spread ?? 0
        guard v.isFinite else { return 0 }
        return min(max(v, SceneOptions.spreads.lowerBound), SceneOptions.spreads.upperBound)
    }

    private func knobValue(_ knob: Species.Knob, _ sp: SpeciesOptions) -> Float {
        switch knob.kind {
        case .amount(let range):
            let v = sp.knobs[knob.key] ?? 0
            return v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : 0
        case .level(let range, let usual):
            let raw = sp.knobs[knob.key] ?? usual
            let v = raw.isFinite ? raw : usual
            return min(max(v, range.lowerBound), range.upperBound)
        case .choice:
            return 0
        }
    }

    private func choiceValue(_ knob: Species.Knob, _ sp: SpeciesOptions, words: [String]) -> String {
        let word = sp.choices[knob.key] ?? words.first ?? ""
        return words.contains(word) ? word : (words.first ?? "")
    }
}

/// The last action's message, kept on screen for a few seconds.
private final class OptionsNotice: ObservableObject {
    @Published var text: String?
    private var token = 0

    func show(_ message: String) {
        text = message
        token += 1
        let current = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self, self.token == current else { return }
            self.text = nil
        }
    }
}

/// A right-aligned, fixed-width, monospaced-digit readout of a slider's value.
private struct ValueText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(mono(10).monospacedDigit())
            .foregroundStyle(Ink.muted)
            .lineLimit(1)
            .frame(width: 76, alignment: .trailing)
    }
}

// MARK: - Number formatting

private func signedPercent(_ fraction: Float) -> String {
    guard fraction.isFinite else { return "0%" }
    let pct = Int((fraction * 100).rounded())
    if pct == 0 { return "0%" }
    return pct > 0 ? "+\(pct)%" : "\(pct)%"
}

private func plainPercent(_ fraction: Float) -> String {
    guard fraction.isFinite else { return "0%" }
    let pct = Int((fraction * 100).rounded())
    return "\(pct)%"
}

private func decimalPlaces(for step: Float) -> Int {
    guard step.isFinite, step > 0 else { return 2 }
    var places = 0
    var s = step
    while places < 4 && abs(s - s.rounded()) > 1e-4 {
        s *= 10
        places += 1
    }
    return places
}

private func numberText(_ value: Float, step: Float) -> String {
    guard value.isFinite else { return "0" }
    let places = decimalPlaces(for: step)
    let scale = pow(Float(10), Float(places))
    let v = (value * scale).rounded() / scale
    let safe: Float = v == 0 ? 0 : v
    return String(format: "%.\(places)f", Double(safe))
}

private func snap(_ value: Double, _ range: ClosedRange<Double>, step: Double) -> Double {
    guard step > 0, value.isFinite else {
        return min(max(value.isFinite ? value : range.lowerBound, range.lowerBound), range.upperBound)
    }
    let snapped = range.lowerBound + ((value - range.lowerBound) / step).rounded() * step
    let clamped = min(max(snapped, range.lowerBound), range.upperBound)
    return (clamped * 1_000_000).rounded() / 1_000_000
}
