import Foundation

extension Checks {
    /// Expected values come from MediaServiceCore's SearchFilterHelper.java
    /// at Android d351ee0. The encoder under test never reads that table.
    static func filters() {
        let single: [(SearchFilters.Field, [String])] = [
            (.date, ["EgQIARAB", "EgQIAhAB", "EgQIAxAB", "EgQIBBAB", "EgQIBRAB"]),
            (.length, ["EgQQARgB", "EgQQARgD", "EgQQARgC"]),
            (.kind, ["EgIQAQ%3D%3D", "EgIQAg%3D%3D", "EgIQAw%3D%3D", "EgIQBA%3D%3D"]),
            (.sort, ["CAI%3D", "CAMSAhAB", "CAESAhAB"]),
        ]
        var probes = 0
        for (field, expected) in single {
            var filters = SearchFilters()
            require(filters.params == nil, "empty search filter")
            for (i, output) in expected.enumerated() {
                filters[field] = i + 1
                require(filters.params == output, "Android search \(field) value \(i + 1)")
                probes += 1
            }
            filters[field] = 0
            require(filters.params == nil, "clear \(field)")
        }

        let sets: [([SearchFilters.Feature], String)] = [
            ([.live], "EgJAAQ%3D%3D"), ([.ultraHD], "EgJwAQ%3D%3D"), ([.hdr], "EgPIAQE%3D"),
            ([.live, .ultraHD], "EgRAAXAB"), ([.ultraHD, .hdr], "EgVwAcgBAQ%3D%3D"),
            ([.live, .ultraHD, .hdr], "EgdAAXAByAEB"),
        ]
        for (tags, expected) in sets {
            var filters = SearchFilters()
            for tag in tags { filters.toggle(tag) }
            require(filters.params == expected, "Android search features \(tags)")
            probes += 1
        }

        let combined = [
            ["EgYIAhABGAE%3D", "EgYIAhABGAM%3D", "EgYIAhABGAI%3D"],
            ["EgYIAxABGAE%3D", "EgYIAxABGAM%3D", "EgYIAxABGAI%3D"],
            ["EgYIBBABGAE%3D", "EgYIBBABGAM%3D", "EgYIBBABGAI%3D"],
        ]
        for (i, series) in combined.enumerated() {
            var filters = SearchFilters()
            filters[.date] = i + 2
            for (j, expected) in series.enumerated() {
                filters[.length] = j + 1
                require(filters.params == expected, "Android date and duration \(i), \(j)")
                probes += 1
            }
        }
        require(probes == 30, "Android search coverage")
        var filters = SearchFilters()
        filters[.length] = 2
        filters.toggle(.live)
        filters[.kind] = 2
        require(filters.params == "EgIQAg%3D%3D" && filters.features.isEmpty, "channel clears video criteria")
        filters[.kind] = 0
        require(!filters.active && filters.params == nil, "reset search filters")
        print("PASS 30 Android search parameter vectors and dependent filters")
    }
}
