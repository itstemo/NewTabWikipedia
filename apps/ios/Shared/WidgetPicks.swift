import Foundation

/// Short, locally written clues for a text-only widget. These never pull in
/// live snippets or images on the Lock Screen. IDs belong to English Wikipedia.
enum WidgetPicks {
    static let articles: [Article] = [
        (3973, "Bicycle", "Two wheels and a chain", "On a bicycle, the chain carries force from the pedals to the rear wheel. Changing gears trades the effort of each pedal stroke for the distance you travel."),
        (89732, "Antikythera mechanism", "An ancient eclipse calculator", "A shipwreck off a Greek island held a device with interlocking bronze gears. Turning them let its owner track astronomical cycles and anticipate eclipses."),
        (235589, "Axolotl", "A salamander that keeps its gills", "An axolotl can grow to adulthood while keeping the feathery external gills that most salamanders lose when they leave the water."),
        (52293, "Origami", "Geometry in a sheet of paper", "A fold can do the work of a compass. Bring one point on a sheet of paper onto another and the crease marks the line halfway between them."),
        (49658, "Aurora", "Why the sky glows green", "When energetic particles collide with oxygen high in the atmosphere, the oxygen can emit the familiar green light of an aurora."),
        (12366, "Graphite", "What a pencil leaves behind", "Graphite is made of carbon atoms arranged in layers. As a pencil moves over paper, tiny flakes separate and leave a dark line."),
        (58261, "Honey bee", "Directions given in a dance", "A returning honey bee can signal the direction and distance of food to other bees. The angle and duration of its waggle run carry different parts of the message."),
        (72907, "Sundial", "Time told by a shadow", "A sundial uses the changing position of a shadow to show local solar time. Solar noon occurs when the Sun crosses the local meridian.")
    ].map { id, title, clue, text in
        Article(pageId: id, title: title, description: clue, extract: text,
                url: URL(string: "https://en.wikipedia.org/wiki/" + title.replacingOccurrences(of: " ", with: "_"))!,
                imageURL: nil)
    }
}
