// SPDX-License-Identifier: GPL-3.0-or-later
// ARES original artwork import/editor.
private struct AresArtworkDraft: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct AresArtworkEditor: View {
    let draft: AresArtworkDraft
    let save: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: Double = 1
    @State private var fill = false
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero

    private func imageRect(_ canvas: CGSize, offset delta: CGSize) -> CGRect {
        let image = draft.image.size
        let xs = canvas.width / max(image.width, 1)
        let ys = canvas.height / max(image.height, 1)
        let scale = (fill ? max(xs, ys) : min(xs, ys)) * CGFloat(zoom)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (canvas.width-size.width)/2 + delta.width*canvas.width,
                      y: (canvas.height-size.height)/2 + delta.height*canvas.height,
                      width: size.width, height: size.height)
    }

    private var preview: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let delta = CGSize(width: offset.width + drag.width/size.width,
                               height: offset.height + drag.height/size.height)
            let frame = imageRect(size, offset: delta)
            ZStack(alignment: .topLeading) {
                Color(red: 0.055, green: 0.06, blue: 0.075)
                Image(uiImage: draft.image).resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($drag) { v, state, _ in state = v.translation }
                .onEnded { v in
                    offset.width = max(-1, min(1, offset.width + v.translation.width/size.width))
                    offset.height = max(-1, min(1, offset.height + v.translation.height/size.height))
                })
        }.aspectRatio(2/3, contentMode: .fit)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    preview.frame(maxWidth: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel("Artwork crop preview")
                    Picker("Layout", selection: $fill) {
                        Text("Fit entire banner").tag(false)
                        Text("Fill cover").tag(true)
                    }.pickerStyle(.segmented)
                    HStack {
                        Text("Zoom")
                        Slider(value: $zoom, in: 0.5...3)
                        Text(String(format: "%.1f×", zoom)).monospacedDigit()
                    }
                    Text("Drag the image to position it. Fit keeps a wide banner visible.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Reset") { zoom = 1; offset = .zero; fill = false }
                }.padding(20)
            }
            .navigationTitle("Adjust artwork")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let canvas = CGSize(width: 800, height: 1200)
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        format.opaque = true
                        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { ctx in
                            UIColor(red: 0.055, green: 0.06, blue: 0.075, alpha: 1).setFill()
                            ctx.fill(CGRect(origin: .zero, size: canvas))
                            draft.image.draw(in: imageRect(canvas, offset: offset))
                        }
                        save(image)
                        dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
    }
}
