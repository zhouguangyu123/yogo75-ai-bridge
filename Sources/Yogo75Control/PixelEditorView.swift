import SwiftUI

struct PixelEditorView: View {
    @EnvironmentObject private var hub: HubStore
    @Binding var frames: [[String]]
    let period: Double
    @ViewState private var selected = 0
    @ViewState private var ink = "#50DCC3"
    @ViewState private var erasing = false
    @ViewState private var playing = false
    @ViewState private var previous: CGPoint?
    private let palette = ["#FFFFFF","#A9B4CA","#FC5B75","#FF914D","#FFD357","#B7ED67",
                           "#41DF91","#50DCC3","#42BCFF","#5384FF","#A379FF","#F17ACC"]
    private let canvasSide: CGFloat = 204
    private let templates = [
        ("波浪", "Wave", ["......",".##...","#..#..","....#.",".....#","......"]),
        ("问号", "Question", [".####.","#....#","...##.","..#...","......","..#..."]),
        ("对勾", "Check", ["......",".....#","....#.","#..#..",".##...","......"]),
        ("交叉", "Cross", ["#....#",".#..#.","..##..","..##..",".#..#.","#....#"])
    ]
    private var current: [String] { frames.indices.contains(selected) ? frames[selected] : StateLedStyle.blank }
    private func replace(_ frame: [String]) {
        guard frames.indices.contains(selected) else { return }
        frames[selected] = frame
    }
    private func loadPattern(_ id: String) {
        if let pattern = StaticPattern(rawValue: id) { replace(pattern.templateFrame) }
    }
    private func paint(_ point: CGPoint, side: CGFloat) {
        guard point.x >= 0, point.y >= 0, point.x < side, point.y < side else { previous = nil; return }
        let from = previous ?? point
        let pitch = side / 6
        let steps = max(1, Int(ceil(max(abs(point.x-from.x), abs(point.y-from.y)) / (pitch/2))))
        var frame = current
        guard frame.count == 36 else { return }
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let x = min(5, max(0, Int((from.x + (point.x-from.x)*t) / pitch)))
            let y = min(5, max(0, Int((from.y + (point.y-from.y)*t) / pitch)))
            frame[6*y + x] = erasing ? "#000000" : ink
        }
        if frame != current { replace(frame) }
        previous = point
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 22) {
                MatrixFace(pixels: current.map { parseHex($0) ?? (0,0,0) })
                    .frame(width: canvasSide, height: canvasSide).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        playing = false
                        paint(event.location, side: canvasSide)
                    }.onEnded { _ in previous = nil })
                    .padding(10).background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.14)))
                    .accessibilityLabel(hub.L("6 × 6 像素画布","6 × 6 pixel canvas"))
                VStack(alignment: .leading, spacing: 12) {
                    Text(hub.L("画笔颜色","Brush color")).font(.headline)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(24)), count: 6), alignment: .leading, spacing: 7) {
                        ForEach(palette, id: \.self) { hex in
                            Button { ink = hex; erasing = false } label: {
                                Circle().fill(Color(hex: hex)).frame(width: 19, height: 19)
                                    .overlay(Circle().stroke(ink == hex && !erasing ? .white : .clear, lineWidth: 2).padding(-2))
                            }.buttonStyle(.plain).accessibilityLabel(hex)
                        }
                    }
                    HStack {
                        ColorPicker(hub.L("自选","Custom"), selection: Binding(get: { Color(hex: ink) }, set: { ink = $0.hex; erasing = false }), supportsOpacity: false)
                            .fixedSize()
                        Toggle(hub.L("橡皮擦","Eraser"), isOn: $erasing).toggleStyle(.button)
                    }
                    HStack {
                        Button(hub.L("清空","Clear")) { replace(StateLedStyle.blank) }
                        Button(hub.L("填充","Fill")) { replace(Array(repeating: ink, count: 36)) }
                        Button(hub.L("水平镜像","Mirror")) {
                            let original = current
                            replace((0..<36).map { original[6*($0/6) + 5 - $0%6] })
                        }
                    }
                    Menu(hub.L("载入模板","Load template")) {
                        ForEach(staticCategoryChoices.dropFirst()) { category in
                            Menu(hub.L(category.zh, category.en)) {
                                ForEach(staticPatternChoices.filter { StaticPattern(rawValue: $0.id)?.category == category.id }) { choice in
                                    Button(hub.L(choice.zh, choice.en)) { loadPattern(choice.id) }
                                }
                            }
                        }
                        Menu(hub.L("经典 (4)", "Classic (4)")) {
                            ForEach(templates.indices, id: \.self) { i in
                                Button(hub.L(templates[i].0, templates[i].1)) {
                                    replace(templates[i].2.joined().map { $0 == "#" ? ink : "#000000" })
                                }
                            }
                        }
                    }.fixedSize()
                }.disabled(playing)
            }
            HStack(spacing: 8) {
                Button { playing.toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                }.disabled(frames.count < 2).accessibilityLabel(hub.L("播放或暂停","Play or pause"))
                ForEach(frames.indices, id: \.self) { i in
                    Button { playing = false; selected = i } label: {
                        HStack(spacing: 5) {
                            MatrixFace(pixels: frames[i].map { parseHex($0) ?? (0,0,0) }).frame(width: 26, height: 26)
                            Text("\(i+1)").monospacedDigit()
                        }.padding(4).background(selected == i ? accent.opacity(0.22) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).accessibilityLabel(hub.L("第 \(i+1) 帧","Frame \(i+1)"))
                }
                Button { frames.append(current); selected = frames.count-1 } label: { Image(systemName: "plus") }
                    .disabled(playing || frames.count >= 4).help(hub.L("复制当前帧","Duplicate frame"))
                Button {
                    let index = selected
                    guard frames.count > 1, frames.indices.contains(index) else { selected = 0; return }
                    selected = max(0, index-1)
                    frames.remove(at: index)
                } label: { Image(systemName: "trash") }
                .disabled(playing || frames.count <= 1).help(hub.L("删除当前帧","Delete frame"))
            }
        }
        .onChange(of: frames.count) { count in
            if selected >= count { selected = max(0, count - 1) }
        }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: UInt64(max(0.1, period / Double(max(1, frames.count))) * 1e9)) }
                catch { return }
                selected = (selected + 1) % max(1, frames.count)
            }
        }
    }
}
