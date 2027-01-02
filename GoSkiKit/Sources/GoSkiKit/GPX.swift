import Foundation

public enum GPX {
    public static func export(_ ride: Ride) -> String {
        let iso = ISO8601DateFormatter()
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="PWC Tracker" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v2">

        """
        for w in ride.summary.waypoints {
            out += "<wpt \(position(w.coordinate))><time>\(iso.string(from: w.time))</time><name>\(escape(w.name))</name></wpt>\n"
        }
        out += "<trk><name>\(escape(ride.summary.title))</name>\n"
        var segment: Int?
        for p in ride.track {
            if p.segment != segment {
                if segment != nil { out += "</trkseg>\n" }
                out += "<trkseg>\n"
                segment = p.segment
            }
            // Element order is fixed by the TrackPointExtension schema: hr, speed, course.
            var ext = ""
            if let hr = p.heartRate { ext += "<gpxtpx:hr>\(Int(hr.rounded()))</gpxtpx:hr>" }
            ext += "<gpxtpx:speed>\(number(p.speed, 2))</gpxtpx:speed>"
            if let course = p.course { ext += "<gpxtpx:course>\(number(course >= 359.95 ? 0 : course, 1))</gpxtpx:course>" }
            out += "<trkpt \(position(p.coordinate))><time>\(iso.string(from: p.time))</time><extensions><gpxtpx:TrackPointExtension>\(ext)</gpxtpx:TrackPointExtension></extensions></trkpt>\n"
        }
        if segment != nil { out += "</trkseg>\n" }
        return out + "</trk></gpx>\n"
    }

    private static func position(_ c: Coordinate) -> String {
        "lat=\"\(number(c.latitude, 7))\" lon=\"\(number(c.longitude, 7))\""
    }

    private static func number(_ value: Double, _ places: Int) -> String {
        String(format: "%.\(places)f", value)
    }

    private static func escape(_ text: String) -> String {
        // Control characters, which pasted text can bring along, make the whole file invalid.
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0xFFFE && $0.value != 0xFFFF }))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
