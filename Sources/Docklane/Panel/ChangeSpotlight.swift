import SwiftUI

/// Dims a picture except for `areas` (fractions of it), which get a white outline.
struct ChangeSpotlight: View {
    let areas: [CGRect]

    var body: some View {
        Canvas { context, size in
            let holes = areas.map { area in
                let frame = CGRect(x: area.minX * size.width, y: area.minY * size.height,
                                   width: area.width * size.width, height: area.height * size.height)
                    .insetBy(dx: -4, dy: -3)
                    .intersection(CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2))
                return Path(roundedRect: frame, cornerRadius: 4, style: .continuous)
            }
            context.drawLayer { shade in
                shade.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.5)))
                shade.blendMode = .destinationOut
                for hole in holes { shade.fill(hole, with: .color(.black)) }
            }
            for hole in holes { context.stroke(hole, with: .color(.white), lineWidth: 1.5) }
        }
        .allowsHitTesting(false)
    }
}
