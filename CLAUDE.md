# ErythemaAnalysis - Claude Code Guide

## Project Overview

ErythemaAnalysis is an iOS app for detecting and quantifying skin erythema (redness) using image analysis. It uses the iOS Vision framework for face detection and segmentation, then applies a direct red filter to highlight areas of redness.

## Project Structure

```
ErythemaAnalysis/
├── ErythemaAnalysis.xcodeproj/    # Xcode project file
├── ErythemaAnalysis/
│   ├── ErythemaAnalysisApp.swift  # App entry point
│   ├── ContentView.swift          # Main UI
│   ├── FilterType.swift           # Filter enum (Original, Direct Red)
│   ├── Shaders.metal              # Metal compute shaders
│   ├── FaceSegmentation.swift     # Face detection & segmentation logic
│   ├── ErythemaAnalyzer.swift     # Erythema analysis & scoring
│   ├── ImageProcessor.swift       # Image processing with Metal
│   ├── PhotoPicker.swift          # Photo library picker
│   ├── Assets.xcassets/           # App icons & colors
│   └── Info.plist                 # App permissions
├── CLAUDE.md                      # This file
└── README.md                      # GitHub README
```

## Building the App

1. Open `ErythemaAnalysis.xcodeproj` in Xcode
2. Select your development team in Signing & Capabilities
3. Connect an iOS device or use the simulator
4. Build and run (Cmd+R)

## Key Components

### Filters

| Filter | Formula | Purpose |
|--------|---------|---------|
| `original` | Passthrough | Show unprocessed image |
| `directRed` | `5G - 2R - 3B + 191.25` | Detect erythema (darker = more red) |

### Face Segmentation Pipeline (FaceSegmentation.swift)

The segmentation follows these steps:

1. **Person Segmentation** (Vision `VNGeneratePersonSegmentationRequest`)
   - Identifies pixels belonging to a person
   - Debug color: **GREEN**

2. **Face Detection** (Vision `VNDetectFaceLandmarksRequest`)
   - Finds face bounding box
   - Debug color: **BLUE**

3. **Face Bounds Expansion**
   - Adds padding for forehead (50% of face height above)
   - Debug color: **CYAN**

4. **Feature Exclusion**
   - Excludes eyes, eyebrows, nose, lips
   - Debug color: **RED**

5. **Skin Color Filtering**
   - Removes non-skin pixels (hair, background)
   - Uses RGB and YCbCr color rules

6. **Connected Component Filtering**
   - Keeps only largest connected region
   - Removes isolated patches

7. **Final Mask**
   - Debug color: **MAGENTA**

### Debug Overlays

When analysis runs, these debug lines are drawn:

| Color | Element |
|-------|---------|
| GREEN | Person segmentation boundary |
| BLUE | Face bounding box from Vision |
| CYAN | Expanded face bounds (includes forehead) |
| RED | Excluded features (eyes, nose, lips, eyebrows) |
| YELLOW | Face contour points (dots) |
| MAGENTA | Final analysis mask boundary |

### Coordinate System

**Vision Framework:**
- Origin: bottom-left
- Coordinates: normalized (0-1)

**CGImage/UIImage:**
- Origin: top-left
- Coordinates: pixels

**Conversion:**
```swift
let imageX = visionX * imageWidth
let imageY = (1.0 - visionY - visionHeight) * imageHeight
```

### Erythema Scoring

- **Area Score**: Percentage of skin pixels showing erythema (0-100)
- **Intensity Score**: Average severity in affected areas (0-100)
- **Overall Score**: Weighted combination (40% area + 60% intensity)

Pixels with grayscale value < 180 (after Direct Red filter) are considered "affected".

## Troubleshooting

### Face Not Detected
- Ensure face is clearly visible and well-lit
- Check console for "Face detection failed" errors
- Vision requires reasonable face size (not too small/far)

### Wrong Region Analyzed
1. Check the debug overlay colors
2. GREEN should outline the person
3. BLUE should be around the face
4. CYAN should include forehead
5. MAGENTA should be the analyzed region

### Forehead Cut Off
- Adjust `foreheadPadding` in `FaceSegmentation.swift`:
```swift
let foreheadPadding = faceBounds.height * 0.5  // Increase this
```

### Non-Face Regions Included
- Check skin color filter thresholds in `isSkinColor()`
- Verify connected component filter is working

## Adding Features

### New Exclusion Region
In `FaceSegmentation.swift`, add to `detectFaceAndLandmarks()`:
```swift
if let newFeature = landmarks.someFeature {
    let region = createExcludedRegion(
        name: "Feature Name",
        landmark: newFeature,
        boundingBox: visionBox,
        imageWidth: width,
        imageHeight: height,
        padding: 5
    )
    excludedRegions.append(region)
}
```

### New Filter
1. Add case to `FilterType.swift`
2. Add kernel function to `Shaders.metal`
3. Update UI in `ContentView.swift` if needed

## Test Images

Test images are available at:
```
/Users/wlewis2/Desktop/face images/
```

These can be loaded via the photo picker to test segmentation accuracy.

## Console Debugging

Add print statements in `FaceSegmentation.swift` to debug coordinates:
```swift
print("Vision bbox: \(visionBox)")
print("Image bbox: \(faceBounds)")
print("Expanded: \(expandedBounds)")
```
