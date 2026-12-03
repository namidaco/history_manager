enum MostPlayedTimeRange {
  custom,
  day,
  day3,
  week,
  month,
  month3,
  month6,
  year,
  allTime,
}

enum HistoryItemsGrouping {
  none,
  successive,
  sameDay,
}

enum TrackSource {
  local, // local listen
  youtube, // imported from yt takeout
  youtubeMusic, // imported from yt takeout
  lastfm, // imported from lastfm export
  spotify, // imported from spotify export
  listenbrainz, // imported from listenbrainz export
  appleMusic, // imported from apple music export
}
