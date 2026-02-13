import SwiftUI
import Photos

struct ContentView: View {
    @State private var selectedImage: UIImage?
    @State private var processedImage: UIImage?
    @State private var selectedFilter: FilterType = .original
    @State private var showingPhotoPicker = false
    @State private var showingSaveAlert = false
    @State private var saveAlertMessage = ""

    // Settings
    @State private var showingSettings = false
    @State private var brightness: Float = 0.0
    @State private var contrast: Float = 1.0

    // Analysis
    @State private var analysisResult: ErythemaAnalysisResult?
    @State private var showingAnalysisResult = false
    @State private var isAnalyzing = false

    private let imageProcessor = ImageProcessor()
    private let erythemaAnalyzer = ErythemaAnalyzer()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image = processedImage ?? selectedImage {
                GeometryReader { geometry in
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }

                // Analysis Result Overlay
                if showingAnalysisResult, let result = analysisResult {
                    VStack {
                        Spacer()
                        AnalysisResultView(result: result) {
                            withAnimation {
                                showingAnalysisResult = false
                                analysisResult = nil
                                processSelectedImage()
                            }
                        }
                        .padding()
                        Spacer()
                    }
                    .background(Color.black.opacity(0.3))
                }
            } else {
                VStack {
                    Spacer()
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 60))
                        .foregroundColor(.gray)
                    Text("Tap the photo button to load an image")
                        .foregroundColor(.gray)
                        .padding()
                    Spacer()
                }
            }

            VStack {
                // Top bar
                HStack {
                    // Load image button
                    Button(action: {
                        showingPhotoPicker = true
                    }) {
                        Image(systemName: "photo.badge.plus")
                            .font(.title2)
                            .foregroundColor(.white)
                            .padding(12)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }

                    Spacer()

                    // Settings button
                    Button(action: {
                        showingSettings.toggle()
                    }) {
                        Image(systemName: "gearshape.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                            .padding(12)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }

                    // Info display
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Erythema Analysis")
                            .font(.caption)
                            .fontWeight(.semibold)
                        if let img = selectedImage {
                            Text("\(Int(img.size.width))x\(Int(img.size.height))")
                                .font(.caption2)
                        }
                    }
                    .foregroundColor(.white)
                    .padding(8)
                    .background(Color.black.opacity(0.5))
                    .cornerRadius(8)
                }
                .padding()

                // Settings panel
                if showingSettings {
                    VStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "sun.max.fill")
                                Text("Brightness: \(brightness, specifier: "%.2f")")
                            }
                            Slider(value: $brightness, in: -1...1, step: 0.01)
                                .onChange(of: brightness) { _, _ in
                                    processSelectedImage()
                                }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "circle.lefthalf.filled")
                                Text("Contrast: \(contrast, specifier: "%.2f")")
                            }
                            Slider(value: $contrast, in: 0...2, step: 0.01)
                                .onChange(of: contrast) { _, _ in
                                    processSelectedImage()
                                }
                        }

                        Button("Reset") {
                            brightness = 0.0
                            contrast = 1.0
                            processSelectedImage()
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                        .background(Color.gray.opacity(0.5))
                        .cornerRadius(8)
                    }
                    .padding()
                    .background(Color.black.opacity(0.8))
                    .cornerRadius(12)
                    .padding(.horizontal)
                    .foregroundColor(.white)
                }

                Spacer()

                // Bottom controls
                VStack(spacing: 12) {
                    // Analyze button (shown when Direct Red filter is selected)
                    if selectedImage != nil && selectedFilter == .directRed {
                        Button(action: {
                            performAnalysis()
                        }) {
                            HStack {
                                if isAnalyzing {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: "waveform.path.ecg")
                                }
                                Text(isAnalyzing ? "Analyzing..." : "Analyze Erythema")
                                    .fontWeight(.semibold)
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Color.red.opacity(0.7))
                            .cornerRadius(20)
                        }
                        .disabled(isAnalyzing)
                    }

                    // Save button
                    if selectedImage != nil {
                        Button(action: {
                            saveCurrentImage()
                        }) {
                            HStack {
                                Image(systemName: "square.and.arrow.down")
                                Text("Save Image")
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.blue.opacity(0.7))
                            .cornerRadius(16)
                        }
                    }

                    // Filter picker
                    HStack(spacing: 20) {
                        ForEach(FilterType.allCases, id: \.self) { filter in
                            FilterButton(
                                filter: filter,
                                isSelected: selectedFilter == filter
                            ) {
                                selectedFilter = filter
                                processSelectedImage()
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom, 30)
            }
        }
        .sheet(isPresented: $showingPhotoPicker) {
            PhotoPicker(selectedImage: $selectedImage)
        }
        .onChange(of: selectedImage) { _, newValue in
            if newValue != nil {
                processSelectedImage()
            }
        }
        .alert("Save Photo", isPresented: $showingSaveAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(saveAlertMessage)
        }
    }

    private func processSelectedImage() {
        guard let image = selectedImage, let processor = imageProcessor else {
            processedImage = nil
            return
        }

        let currentBrightness = brightness
        let currentContrast = contrast
        let currentFilter = selectedFilter

        DispatchQueue.global(qos: .userInitiated).async {
            let result = processor.processImage(
                image,
                filter: currentFilter,
                brightness: currentBrightness,
                contrast: currentContrast
            )
            DispatchQueue.main.async {
                processedImage = result
            }
        }
    }

    private func performAnalysis() {
        guard let image = selectedImage, let analyzer = erythemaAnalyzer else { return }

        isAnalyzing = true

        DispatchQueue.global(qos: .userInitiated).async {
            let result = analyzer.analyze(
                image: image,
                brightness: brightness,
                contrast: contrast
            )

            DispatchQueue.main.async {
                isAnalyzing = false
                if let result = result {
                    analysisResult = result
                    processedImage = result.annotatedImage
                    showingAnalysisResult = true
                }
            }
        }
    }

    private func saveCurrentImage() {
        guard let imageToSave = processedImage ?? selectedImage else { return }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    saveAlertMessage = "Photo library access denied"
                    showingSaveAlert = true
                }
                return
            }

            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAsset(from: imageToSave)
            } completionHandler: { success, error in
                DispatchQueue.main.async {
                    if success {
                        saveAlertMessage = "Photo saved to library"
                    } else {
                        saveAlertMessage = "Failed to save: \(error?.localizedDescription ?? "Unknown error")"
                    }
                    showingSaveAlert = true
                }
            }
        }
    }
}

// MARK: - Filter Button

struct FilterButton: View {
    let filter: FilterType
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(filter.previewColor)
                    .frame(width: 70, height: 70)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? Color.white : Color.clear, lineWidth: 3)
                    )

                Text(filter.shortName)
                    .font(.caption)
                    .foregroundColor(.white)
            }
        }
    }
}

// MARK: - Analysis Result View

struct AnalysisResultView: View {
    let result: ErythemaAnalysisResult
    let onDismiss: () -> Void

    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var isMinimized = false

    var body: some View {
        VStack(spacing: isMinimized ? 8 : 16) {
            // Drag handle
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.gray.opacity(0.5))
                .frame(width: 40, height: 4)
                .padding(.top, 8)

            if isMinimized {
                // Minimized view
                HStack {
                    Image(systemName: "flame.fill")
                        .foregroundColor(.red)
                    Text("Overall: \(result.overallScore)")
                        .font(.headline)
                    Spacer()
                    Button(action: { withAnimation { isMinimized = false } }) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption)
                    }
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.gray)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            } else {
                // Full view
                HStack {
                    Image(systemName: "flame.fill")
                        .foregroundColor(.red)
                    Text("Erythema Analysis")
                        .font(.headline)
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.gray)
                    }
                }

                // Scores
                HStack(spacing: 20) {
                    ScoreGauge(title: "Area", score: result.areaScore, color: .blue)
                    ScoreGauge(title: "Intensity", score: result.intensityScore, color: .orange)
                    ScoreGauge(title: "Overall", score: result.overallScore, color: .red)
                }

                // Debug Legend
                VStack(alignment: .leading, spacing: 6) {
                    Text("DEBUG OVERLAY LEGEND")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(.gray)

                    VStack(alignment: .leading, spacing: 4) {
                        LegendItem(color: .green, text: "Person segmentation")
                        LegendItem(color: .blue, text: "Face bounding box (Vision)")
                        LegendItem(color: .cyan, text: "Expanded face region")
                        LegendItem(color: .red, text: "Excluded features (eyes, nose, lips)")
                        LegendItem(color: .yellow, text: "Face contour points")
                        LegendItem(color: Color(red: 1, green: 0, blue: 1), text: "Final analysis boundary")
                    }
                }
                .padding(.vertical, 8)

                // Heat Map Legend
                VStack(alignment: .leading, spacing: 6) {
                    Text("HEAT MAP")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(.gray)

                    HeatMapGradientBar()
                        .frame(height: 16)
                        .cornerRadius(4)

                    HStack {
                        Text("Healthy")
                            .font(.caption2)
                        Spacer()
                        Text("Moderate")
                            .font(.caption2)
                        Spacer()
                        Text("Severe")
                            .font(.caption2)
                    }
                    .foregroundColor(.gray)
                }

                // Details
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "square.grid.2x2")
                            .font(.caption)
                        Text("Analyzed: \(result.totalSkinPixels.formatted()) skin pixels")
                            .font(.caption)
                    }
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundColor(.orange)
                        Text("Affected: \(result.affectedPixels.formatted()) pixels (\(result.areaScore)%)")
                            .font(.caption)
                    }
                }

                Button(action: { withAnimation { isMinimized = true } }) {
                    HStack {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                        Text("Minimize")
                    }
                    .font(.caption)
                    .foregroundColor(.gray)
                }
                .padding(.top, 4)
            }
        }
        .padding()
        .background(Color.black.opacity(0.9))
        .cornerRadius(16)
        .foregroundColor(.white)
        .offset(x: offset.width, y: offset.height)
        .gesture(
            DragGesture()
                .onChanged { gesture in
                    offset = CGSize(
                        width: lastOffset.width + gesture.translation.width,
                        height: lastOffset.height + gesture.translation.height
                    )
                }
                .onEnded { _ in
                    lastOffset = offset
                }
        )
        .shadow(color: .black.opacity(0.3), radius: 10, x: 0, y: 5)
    }
}

struct LegendItem: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 20, height: 4)
            Text(text)
                .font(.caption2)
        }
    }
}

struct ScoreGauge: View {
    let title: String
    let score: Int
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.gray.opacity(0.3), lineWidth: 8)
                    .frame(width: 60, height: 60)

                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .frame(width: 60, height: 60)
                    .rotationEffect(.degrees(-90))

                Text("\(score)")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
            }
            Text(title)
                .font(.caption)
                .foregroundColor(.gray)
        }
    }
}

struct HeatMapGradientBar: View {
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color(red: 0.2, green: 0.86, blue: 0.2), Color(red: 0.78, green: 0.86, blue: 0.2)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geometry.size.width * 0.25)

                LinearGradient(
                    colors: [Color(red: 0.78, green: 0.86, blue: 0.2), Color(red: 1.0, green: 0.78, blue: 0)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geometry.size.width * 0.25)

                LinearGradient(
                    colors: [Color(red: 1.0, green: 0.78, blue: 0), Color(red: 1.0, green: 0.4, blue: 0)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geometry.size.width * 0.25)

                LinearGradient(
                    colors: [Color(red: 1.0, green: 0.4, blue: 0), Color(red: 1.0, green: 0, blue: 0)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geometry.size.width * 0.25)
            }
        }
    }
}

#Preview {
    ContentView()
}
