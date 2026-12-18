require_relative 'music_dedupe'

def track(id, album, count, name: "Song", duration: 200.0, status: "subscription")
  {"persistentID" => id, "name" => name, "artist" => "Band", "album" => album, "duration" => duration,
   "trackCount" => count, "playedCount" => 0, "cloudStatus" => status}
end

def check(label, expected, *tracks)
  actual = duplicates(tracks).map { |drop, keep| [drop["persistentID"], keep["persistentID"]] }
  raise "#{label}: expected #{expected}, got #{actual}" unless actual == expected
end

check "single and EP drop for album", [["s", "a"], ["e", "a"]],
      track("s", "Song - Single", 1), track("e", "Song - EP", 5), track("a", "Record", 12)
check "feature credit ignored", [["s", "a"]],
      track("s", "Song - Single", 1, name: "Song (feat. Guest)"), track("a", "Record", 12)
check "standard drops for deluxe", [["std", "dlx"]],
      track("std", "Record (Live)", 10), track("dlx", "Record (Deluxe / Live)", 14)
check "unrelated albums both kept", [],
      track("a", "Record", 10), track("b", "Greatest Hits", 30)
check "different recording kept", [],
      track("s", "Song - Single", 1), track("a", "Live Record", 12, duration: 260)
check "different edit kept", [],
      track("s", "Song - Single", 1, duration: 200), track("a", "Record", 12, duration: 201)
check "lengths chained past slop kept", [["b", "c"]],
      track("a", "Song - Single", 1, duration: 199.2), track("b", "Song - EP", 5, duration: 199.6), track("c", "Record", 12, duration: 200)
check "live tag ignored", [["s", "a"]],
      track("s", "Song - Single", 1), track("a", "Record (Live)", 12, name: "Song (Live)")
check "ignored artist skipped", [],
      track("s", "Song - Single", 1).merge("artist" => "Goodlettsville Pentecostal Church"), track("a", "Record", 12).merge("artist" => "Goodlettsville Pentecostal Church")
check "single kept until album releases", [],
      track("s", "Song - Single", 1), track("a", "Record", 12, status: "prerelease")
puts "ok"
