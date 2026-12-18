require 'common'
require 'json'
require 'open3'

DELETE = ARGV.include?("--delete")
REVIEW_PLAYLIST = "Duplicates"
REPORT = File.expand_path("~/Desktop/music-duplicates.md")
DURATION_SLOP = 0.5
UNPLAYABLE = ["prerelease", "no longer available"]
IGNORED_ARTISTS = /goodlettsville/i
TITLE_TAG = /\s*[(\[]((feat|ft|with)\.? [^)\]]*|live)[)\]]/i
EDITION = /\s*[(\[][^)\]]*[)\]]|\s+-\s+(single|ep)$/i

DUMP_LIBRARY = <<~JS
  const tracks = Application('Music').libraryPlaylists[0].tracks;
  const cols = ['persistentID', 'name', 'artist', 'album', 'duration', 'trackCount', 'playedCount', 'cloudStatus'];
  const data = cols.map(c => tracks[c]());
  JSON.stringify(data[0].map((_, i) => Object.fromEntries(cols.map((c, j) => [c, data[j][i]]))));
JS

DUMP_PLAYLISTS = <<~JS
  function run([skip]) {
    const playlists = Application('Music').userPlaylists;
    const ids = playlists.persistentID(), names = playlists.name(), smart = playlists.smart(), kinds = playlists.specialKind();
    const out = {};
    ids.forEach((id, i) => {
      if (smart[i] || kinds[i] !== 'none' || names[i] === skip) return;
      try { out[id] = playlists[i].tracks.persistentID(); } catch (e) {}
    });
    return JSON.stringify(out);
  }
JS

FILL_REVIEW_PLAYLIST = <<~JS
  function run([name, ...ids]) {
    const m = Application('Music');
    const lib = m.libraryPlaylists[0];
    m.userPlaylists.whose({name})().forEach(p => p.delete());
    const playlist = m.UserPlaylist({name}).make();
    ids.forEach(id => m.duplicate(lib.tracks.whose({persistentID: id})[0], {to: playlist}));
    return JSON.stringify(ids.length);
  }
JS

DELETE_DUPLICATES = <<~JS
  function run([json]) {
    const m = Application('Music');
    const lib = m.libraryPlaylists[0];
    const find = id => lib.tracks.whose({persistentID: id})[0];
    const pairs = JSON.parse(json);
    pairs.forEach(({drop, keep, playlists, plays}) => {
      const kept = find(keep);
      playlists.forEach(id => m.duplicate(kept, {to: m.userPlaylists.whose({persistentID: id})[0]}));
      if (plays > 0) kept.playedCount = kept.playedCount() + plays;
      find(drop).delete();
    });
    return JSON.stringify(pairs.length);
  }
JS

def jxa(script, *args)
  out, status = Open3.capture2("osascript", "-l", "JavaScript", "-e", script, *args)
  error "osascript failed" unless status.success?
  JSON.parse(out)
end

def normalize(str)
  str.to_s.gsub(TITLE_TAG, "").downcase.gsub(/[^a-z0-9]+/, " ").strip
end

def lead_artist(track)
  normalize(track["artist"].to_s.split(/,| & | feat\.? | ft\. /i).first)
end

def album_family(track)
  normalize(track["album"].to_s.gsub(EDITION, ""))
end

def release_rank(track)
  album = track["album"].to_s
  count = track["trackCount"]
  return 0 if album.end_with?(" - Single") || count.between?(1, 3)
  return 1 if album.end_with?(" - EP") || count.between?(4, 6)
  2
end

def keeper(cluster)
  cluster.reject { |t| UNPLAYABLE.include?(t["cloudStatus"]) }
         .max_by { |t| [release_rank(t), t["trackCount"], t["playedCount"]] }
end

def redundant?(track, keep)
  return false if (track["duration"] - keep["duration"]).abs > DURATION_SLOP
  release_rank(track) < 2 || album_family(track) == album_family(keep)
end

def same_recordings(tracks)
  tracks.sort_by { |t| t["duration"] }
        .slice_when { |a, b| b["duration"] - a["duration"] > DURATION_SLOP }
        .select { |cluster| cluster.size > 1 }
end

def duplicates(tracks)
  tracks.reject { |t| t["artist"].to_s.match?(IGNORED_ARTISTS) }.group_by { |t| [lead_artist(t), normalize(t["name"])] }.values.flat_map do |group|
    same_recordings(group).flat_map do |cluster|
      keep = keeper(cluster)
      next [] if keep.nil?
      (cluster - [keep]).select { |t| redundant?(t, keep) }.map { |t| [t, keep] }
    end
  end
end

def delete_pairs(pairs)
  playlists = jxa(DUMP_PLAYLISTS, REVIEW_PLAYLIST)
  pairs.map do |drop, keep|
    missing = playlists.select { |_, ids| ids.include?(drop["persistentID"]) && !ids.include?(keep["persistentID"]) }.keys
    {drop: drop["persistentID"], keep: keep["persistentID"], playlists: missing, plays: drop["playedCount"]}
  end
end

def report_section(drop, keep)
  return "Single/EP already on a bigger release" if release_rank(drop) < 2
  return "Same album twice" if drop["album"] == keep["album"]
  "Standard edition, deluxe kept"
end

def report_cell(str)
  str.to_s.gsub("|", "\\|")
end

def length(track)
  "%d:%05.2f" % track["duration"].divmod(60)
end

def write_report(pairs)
  lines = ["# Music duplicates", "", "#{pairs.size} copies to remove. Each row: the copy that goes, and the album whose copy stays.", ""]
  pairs.group_by { |drop, keep| report_section(drop, keep) }.each do |section, rows|
    lines += ["## #{section} (#{rows.size})", "", "| Artist | Song | Removed from | Kept on | Length (removed / kept) |", "|---|---|---|---|---|"]
    rows.sort_by { |drop, _| [drop["artist"].to_s.downcase, drop["name"].to_s.downcase] }.each do |drop, keep|
      lines << "| #{report_cell(drop["artist"])} | #{report_cell(drop["name"])} | #{report_cell(drop["album"])} | #{report_cell(keep["album"])} | #{length(drop)} / #{length(keep)} |"
    end
    lines << ""
  end
  File.write(REPORT, lines.join("\n"))
end

if __FILE__ == $0
  pairs = duplicates(jxa(DUMP_LIBRARY))
  info "#{pairs.size} duplicates"
  exit if pairs.empty?

  if DELETE
    info "Deleted #{jxa(DELETE_DUPLICATES, delete_pairs(pairs).to_json)} tracks"
  else
    write_report(pairs)
    info "Wrote #{REPORT}"
    info "Added #{jxa(FILL_REVIEW_PLAYLIST, REVIEW_PLAYLIST, *pairs.map { |drop, _| drop["persistentID"] })} tracks to \"#{REVIEW_PLAYLIST}\", rerun with --delete to remove them"
  end
end
