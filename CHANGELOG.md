## 1.10.1

- `addDayRowsReplacedListener` gets the previous rows when the grouping changes, before the history refreshes

## 1.10.0

- `HistoryItemsGrouping` (none / successive / sameDay)
- `sameDay` shows all items of a day that share a sub item as one row
- `itemsGrouping` replaces `groupSuccessiveItems`, 

## 1.9.0

- `groupSuccessiveItems` shows successive items of a day as one row, `dayRows` has the rows of each day and scroll positions follow it

## 1.8.7

- `createScrollController()` lets the app give the history its own scroll controller (ex: smooth wheel scrolling)

## 1.8.6

- Replacing items (ex: a new track path) removes the ones that became equal to another item at the same date

## 1.8.5

- `TrackSource.appleMusic` for listens imported from an Apple Music export

## 1.8.4

- Write files atomically to protect against corruption (if killed midway)

## 1.8.0

- Most played lists keep one entry per item with the right first and last listen, listens are inserted in order and items left without listens are removed
- Removing every source deletes the day files
- Time ranges are exact to the millisecond, `DateRange.wholeDays` for whole day picks
- Duplicated listens are found across time bucket edges, a day stays sorted when a duplicate replaces a listen
- An empty day list dedupes and sorts no days, only null means every day
- Removals and replacements wait for a running import instead of being overwritten by it
- Listens with unknown dates no longer count as the oldest day
- `ListensSortedMap.sortAllInternalLists` is removed, `assignAll` sorts on its own
