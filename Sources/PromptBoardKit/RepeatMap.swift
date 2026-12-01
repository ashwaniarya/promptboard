public enum RepeatMap {
    public static func swapping(_ map: [Int: Int], _ first: Int, _ second: Int) -> [Int: Int] {
        var result = map
        result[first] = map[second]
        result[second] = map[first]
        return result
    }

    public static func removing(_ map: [Int: Int], at removed: Int) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: map.compactMap { key, value in
            key == removed ? nil : (key > removed ? key - 1 : key, value)
        })
    }
}
