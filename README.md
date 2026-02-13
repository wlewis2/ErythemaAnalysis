# ErythemaAnalysis

An iOS app for detecting and quantifying skin erythema (redness) using computer vision and image processing.

## Features

- **Face Detection**: Automatically detects faces using Apple's Vision framework
- **Skin Segmentation**: Isolates facial skin while excluding eyes, eyebrows, nose, and lips
- **Erythema Detection**: Uses a direct red filter formula to highlight areas of redness
- **Heat Map Visualization**: Color-coded overlay showing severity (green = healthy, red = severe)
- **Quantitative Scoring**: Provides area, intensity, and overall erythema scores (0-100)
- **Debug Visualization**: Colored overlays showing each step of the segmentation process

## How It Works

### Direct Red Filter Formula

The app uses the formula:
```
Erythema = 5G - 2R - 3B + 191.25
```

Where R, G, B are the red, green, and blue channel values. This formula:
- Produces lighter output for normal skin
- Produces darker output for red/inflamed skin

### Segmentation Pipeline

1. **Person Segmentation** - Identifies pixels belonging to a person
2. **Face Detection** - Locates the face bounding box
3. **Bounds Expansion** - Adds padding to include the forehead
4. **Feature Exclusion** - Removes eyes, eyebrows, nose, and lips
5. **Skin Color Filtering** - Removes non-skin pixels (hair, background)
6. **Connected Component Analysis** - Keeps only the largest connected region

### Debug Overlay Colors

| Color | Meaning |
|-------|---------|
| Green | Person segmentation boundary |
| Blue | Face bounding box (from Vision) |
| Cyan | Expanded face region |
| Red | Excluded features |
| Yellow | Face contour points |
| Magenta | Final analysis boundary |

## Requirements

- iOS 17.0+
- Xcode 15.0+
- iPhone or iPad with camera (for photo capture) or photo library access

## Installation

1. Clone this repository:
   ```bash
   git clone https://github.com/YOUR_USERNAME/ErythemaAnalysis.git
   ```

2. Open `ErythemaAnalysis.xcodeproj` in Xcode

3. Select your development team in Signing & Capabilities

4. Build and run on your device or simulator

## Usage

1. Tap the photo button to load an image from your photo library
2. Select "Erythema" filter to apply the direct red transformation
3. Tap "Analyze Erythema" to run the full analysis
4. View the heat map overlay and scores
5. Tap "Save Image" to save the analyzed image

## Scoring

- **Area Score** (0-100): Percentage of analyzed skin showing erythema
- **Intensity Score** (0-100): Average severity in affected areas
- **Overall Score** (0-100): Weighted combination (40% area + 60% intensity)

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

### Development Notes

- The face segmentation logic is in `FaceSegmentation.swift`
- The erythema analysis and scoring is in `ErythemaAnalyzer.swift`
- Metal shaders are in `Shaders.metal`
- See `CLAUDE.md` for detailed technical documentation

## License

This project is open source. See LICENSE file for details.

## Disclaimer

This app is intended for research and educational purposes only. It is not a medical device and should not be used for diagnosis or treatment of any medical condition. Always consult a healthcare professional for medical advice.

## Acknowledgments

- Apple Vision Framework for face detection and segmentation
- Metal for GPU-accelerated image processing
