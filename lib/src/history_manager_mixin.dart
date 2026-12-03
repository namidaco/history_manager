// ignore_for_file: non_constant_identifier_names, avoid_rx_value_getter_outside_obx

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:dart_extensions/dart_extensions.dart';
import 'package:nampack/reactive/reactive.dart';

import 'package:history_manager/src/models/history_prepare_info.dart';
import 'package:history_manager/src/models/history_scroll_info.dart';
import 'package:history_manager/src/models/value_sorted_map.dart';

import 'enums.dart';
import 'models/date_range.dart';
import 'models/item_with_date.dart';

part 'history_day_rows.dart';
part 'history_days_repair.dart';

/// Main Item gets stored inside main map, while Sub Item is used with most played maps.
///
/// History is saved in chunks by days.
mixin HistoryManager<T extends ItemWithDate, E> {
  E mainItemToSubItem(T item);

  /// Return history map along with sorted entries, See [updateMostPlayedPlaylist] for sorting.
  /// [repairDays] runs [HistoryDaysRepair] over the loaded days.
  Future<HistoryPrepareInfo<T, E>> prepareAllHistoryFilesFunction(String directoryPath, {bool repairDays = false});

  /// [prepareHistoryFile] repairs the days until this is true, see [onHistoryDaysRepaired].
  bool get didRepairHistoryDays;
  void onHistoryDaysRepaired();

  Map<String, dynamic> itemToJson(T item);

  String get HISTORY_DIRECTORY;

  Rx<MostPlayedTimeRange> get currentMostPlayedTimeRange;
  Rx<DateRange> get mostPlayedCustomDateRange;
  Rx<bool> get mostPlayedCustomIsStartOfDay;

  double daysToSectionExtent(List<int> days);

  double dayToSectionExtent(int day, double itemExtent, double headerExtent) {
    final dayItems = historyMap.value[day];
    final rowsCount = dayItems == null ? 0 : dayRows.countOf(day, dayItems);
    return headerExtent + (rowsCount * itemExtent);
  }

  static DateTime daysSince1970ToDate(int days) {
    final utc = DateTime.utc(1970).add(Duration(days: days));
    return DateTime(utc.year, utc.month, utc.day);
  }

  static int daysSince1970ToMilliseconds(int day) => daysSince1970ToDate(day).millisecondsSinceEpoch;

  List<int> getHistoryYears() {
    final years = <int>[];
    final oldestDaySinceEpoch = oldestDay;
    if (oldestDaySinceEpoch == null) return years;
    final newestDaySinceEpoch = historyMap.value.keys.first;
    final newestYear = daysSince1970ToDate(newestDaySinceEpoch).year;
    final oldestYear = daysSince1970ToDate(oldestDaySinceEpoch).year;

    final diff = (newestYear - oldestYear).abs();
    for (int i = 0; i <= diff; i++) {
      years.add(newestYear - i);
    }
    return years;
  }

  // ============================================

  final totalHistoryItemsCount = (-1).obs;
  final modifiedDays = Rxn<void>();
  final latestUpdatedMostPlayedItem = Rxn<E>();
  void Function()? onTopItemsMapModified;

  Iterable<T> get historyTracks sync* {
    final map = historyMap.value;
    for (final trs in map.values) {
      yield* trs;
    }
  }

  Iterable<T> get historyTracksR sync* {
    final map = historyMap.valueR;
    for (final trs in map.values) {
      yield* trs;
    }
  }

  /// days <= 0 only hold listens with unknown dates.
  int? get oldestDay => historyMap.value.lastKeyBefore(0);
  int? get oldestDayR => historyMap.valueR.lastKeyBefore(0);

  T? get oldestTrack => historyMap.value[oldestDay]?.lastOrNull;
  T? get newestTrack => historyMap.value.values.firstOrNull?.firstOrNull;
  Iterable<int> get historyDays => historyMap.value.keys;

  T? get oldestTrackR => historyMap.valueR[oldestDayR]?.lastOrNull;
  T? get newestTrackR => historyMap.valueR.values.firstOrNull?.firstOrNull;
  Iterable<int> get historyDaysR => historyMap.valueR.keys;

  /// History tracks mapped by `days since 1970`.
  ///
  /// Sorted by newest date, i.e. newest list would be the first.
  ///
  /// For each List, the tracks are added to the first index, i.e. newest track would be the first.
  final Rx<SplayTreeMap<int, List<T>>> historyMap = SplayTreeMap<int, List<T>>((date1, date2) => date2.compareTo(date1)).obs;

  final topTracksMapListens = ListensSortedMap<E>().obs;
  final topTracksMapListensTemp = ListensSortedMap<E>().obs;
  Iterable<E> get currentMostPlayedTracks => currentTopTracksMapListens.keysSortedByValue;
  ListensSortedMap<E> get currentTopTracksMapListens {
    final isAll = currentMostPlayedTimeRange.value == MostPlayedTimeRange.allTime;
    return isAll ? topTracksMapListens.value : topTracksMapListensTemp.value;
  }

  Rx<ListensSortedMap<E>> currentTopTracksMapListensReactive(MostPlayedTimeRange currentTimeRange) {
    final isAll = currentTimeRange == MostPlayedTimeRange.allTime;
    return isAll ? topTracksMapListens : topTracksMapListensTemp;
  }

  ScrollController createScrollController() => ScrollController();
  late final ScrollController scrollController = createScrollController();
  late final highlightedItem = Rxn<HistoryScrollInfo>();

  /// which items of a day are shown as one row.
  Rx<HistoryItemsGrouping>? get itemsGrouping => null;

  HistoryDayRows<T> get dayRows => _dayRows;
  late HistoryDayRows<T> _dayRows = _initDayRows();

  HistoryDayRows<T> _initDayRows() {
    itemsGrouping?.addListener(_onItemsGroupingChanged);
    return _createDayRows();
  }

  HistoryDayRows<T> _createDayRows() {
    final grouping = itemsGrouping?.value;
    return switch (grouping) {
      null || HistoryItemsGrouping.none => HistoryDayRows<T>(),
      HistoryItemsGrouping.successive => _SuccessiveDayRows(this),
      HistoryItemsGrouping.sameDay => _SameDayRows(this),
    };
  }

  final _dayRowsReplacedListeners = <HistoryDayRowsReplacedListener<T>>[];

  /// called before the history refreshes with the new rows, ex: to keep the shown rows in place.
  void addDayRowsReplacedListener(HistoryDayRowsReplacedListener<T> listener) => _dayRowsReplacedListeners.add(listener);
  void removeDayRowsReplacedListener(HistoryDayRowsReplacedListener<T> listener) => _dayRowsReplacedListeners.remove(listener);

  void _onItemsGroupingChanged() {
    final previousRows = _dayRows;
    previousRows._dispose();
    _dayRows = _createDayRows();
    highlightedItem.value = null; // -- its indices are for the old rows
    for (final listener in _dayRowsReplacedListeners) {
      listener(previousRows);
    }
    historyMap.refresh();
  }

  int? currentScrollPositionToDay(double itemExtent, double headerExtent, {double topPadding = 0.0}) {
    double? offsetPre = scrollController.positions.lastOrNull?.pixels;
    if (offsetPre == null || offsetPre <= 0) {
      final newestDay = historyMap.value.keys.firstOrNull;
      return newestDay;
    }
    offsetPre -= topPadding;
    double offsetToCover = 0;
    int? currentDay;
    for (final e in historyMap.value.entries) {
      currentDay = e.key;
      offsetToCover += headerExtent;
      if (offsetToCover >= offsetPre) break;
      final rowsCount = dayRows.countOf(e.key, e.value);
      offsetToCover += rowsCount * itemExtent;
      if (offsetToCover >= offsetPre) break;
    }
    return currentDay;
  }

  HistoryScrollInfo getListenScrollPosition({
    required final int listenMS,
    final int extraItemsOffset = 2,
  }) {
    final targetDay = listenMS.toDaysSince1970();

    int daysToScroll = 0;
    int itemsToScroll = 0;

    for (final e in historyMap.value.entries) {
      if (e.key <= targetDay) break;
      daysToScroll++;
      itemsToScroll += dayRows.countOf(e.key, e.value);
    }
    daysToScroll += 1;

    final itemSmallList = historyMap.value[targetDay]!;
    final itemIndex = itemSmallList.indexWhere((element) => element.dateAddedMS == listenMS);
    final indexOfSmallList = dayRows.rowIndexOf(targetDay, itemSmallList, itemIndex);
    itemsToScroll += indexOfSmallList;
    itemsToScroll -= extraItemsOffset;

    return HistoryScrollInfo(
      indexOfSmallList: indexOfSmallList,
      dayToHighLight: targetDay,
      itemsToScroll: itemsToScroll,
      daysToScroll: daysToScroll,
    );
  }

  /// returns how many listens got added.
  Future<int> addTracksToHistoryImportPreventDuplicates(Iterable<T> tracks) async {
    if (!isHistoryLoaded) await _historyLoadCompleter.future;
    if (_isIdle) await _idleCompleter.future;
    final datesAdded = addTracksToHistoryOnly(tracks, preventDuplicate: true);
    if (datesAdded.isEmpty) return 0;
    final removedCount = removeDuplicatedItems(datesAdded);
    sortHistoryTracks(datesAdded);
    updateMostPlayedPlaylist();
    historyMap.refresh();
    await saveHistoryToStorage(datesAdded);
    return datesAdded.length - removedCount;
  }

  Future<List<int>> addTracksToHistory(Iterable<T> tracks) async {
    if (!isHistoryLoaded) await _historyLoadCompleter.future;
    if (_isIdle) await _idleCompleter.future;
    final daysToSave = addTracksToHistoryOnly(tracks);
    updateMostPlayedPlaylist(tracks);
    _dayRows._refreshAfterAddingItems(historyMap);
    await saveHistoryToStorage(daysToSave);
    return daysToSave;
  }

  /// adds [tracks] to [historyMap] and returns [daysToSave], to be used by [saveHistoryToStorage].
  ///
  /// By using this instead of [addTracksToHistory], you gurantee that you WILL call:
  /// [updateMostPlayedPlaylist], [saveHistoryToStorage].
  /// Use this ONLY when continuously adding large number of tracks in a short span, such as adding from youtube or lastfm history.
  List<int> addTracksToHistoryOnly(Iterable<T> tracks, {bool preventDuplicate = false}) {
    final daysToSave = <int>[];
    final map = historyMap.value;
    bool addedNewDay = false;
    int totalAdded = 0;
    for (var twd in tracks) {
      final dateAddedMS = twd.dateAddedMS;
      final day = dateAddedMS.toDaysSince1970();
      final tracks = map[day];
      if (tracks != null) {
        final index = _firstIndexAtOrBefore(tracks, dateAddedMS);
        final isDuplicate = preventDuplicate && (_containsAtDate(tracks, index, twd) || _isInAdjacentDay(map, day, twd));
        if (isDuplicate) {
          // dont add
        } else {
          daysToSave.add(day);
          tracks.insert(index, twd);
          totalAdded++;
        }
      } else if (preventDuplicate && _isInAdjacentDay(map, day, twd)) {
        // dont add
      } else {
        daysToSave.add(day);
        map[day] = <T>[twd];
        addedNewDay = true;
        totalAdded++;
      }
    }

    if (totalAdded > 0) totalHistoryItemsCount.value += totalAdded;
    if (addedNewDay) modifiedDays.refresh();
    return daysToSave;
  }

  /// listens saved in another timezone (or by older versions) can sit in the day before or after.
  bool _isInAdjacentDay(Map<int, List<T>> map, int day, T item) {
    return _isInDay(map, day - 1, item) || _isInDay(map, day + 1, item);
  }

  bool _isInDay(Map<int, List<T>> map, int day, T item) {
    final dayTracks = map[day];
    if (dayTracks == null) return false;
    final index = _firstIndexAtOrBefore(dayTracks, item.dateAddedMS);
    return _containsAtDate(dayTracks, index, item);
  }

  /// [index] is the first item at or before [item]'s date, equal items share its date.
  static bool _containsAtDate<I extends ItemWithDate>(List<I> dayTracks, int index, I item) {
    final dateMS = item.dateAddedMS;
    for (int i = index; i < dayTracks.length; i++) {
      final existing = dayTracks[i];
      if (existing.dateAddedMS != dateMS) return false;
      if (existing == item) return true;
    }
    return false;
  }

  static int _firstIndexAtOrBefore<I extends ItemWithDate>(List<I> dayTracks, int dateMS) {
    if (dayTracks.isEmpty || dateMS >= dayTracks.first.dateAddedMS) return 0;
    int low = 1;
    int high = dayTracks.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (dayTracks[mid].dateAddedMS > dateMS) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// [inDays] null checks every day.
  int removeDuplicatedItemsAllowMultiSourceDuplicates([Iterable<int>? inDays]) {
    final map = historyMap.value;
    int totalRemoved = 0;

    if (inDays != null) {
      for (final day in inDays.toSet()) {
        final trs = map[day];
        if (trs != null) {
          totalRemoved += trs.removeDuplicates();
        }
      }
    } else {
      map.forEach((key, value) {
        totalRemoved += value.removeDuplicates();
      });
    }

    if (totalRemoved > 0) totalHistoryItemsCount.value -= totalRemoved;
    historyMap.refresh();
    return totalRemoved;
  }

  /// [inDays] null checks every day.
  int removeDuplicatedItems([Iterable<int>? inDays]) {
    final map = historyMap.value;
    int totalRemoved = 0;

    if (inDays != null) {
      for (final day in inDays.toSet()) {
        final trs = map[day];
        if (trs != null) {
          totalRemoved += _removeDuplicatesFromList(trs);
        }
      }
    } else {
      map.forEach((key, value) {
        totalRemoved += _removeDuplicatesFromList(value);
      });
    }

    if (totalRemoved > 0) totalHistoryItemsCount.value -= totalRemoved;
    historyMap.refresh();
    return totalRemoved;
  }

  Future<int> removeSourcesTracksFromHistory(List<TrackSource> sources, {bool removeMultiSourceDuplicates = false, DateTime? oldestDate, DateTime? newestDate}) async {
    if (sources.isEmpty && removeMultiSourceDuplicates == false) return 0;
    if (!isHistoryLoaded) await _historyLoadCompleter.future;
    if (_isIdle) await _idleCompleter.future;

    int totalRemoved = 0;
    final List<int> daysToSave;

    // -- remove all sources (i.e all history)
    if (oldestDate == null && newestDate == null && sources.isEqualTo(TrackSource.values)) {
      totalRemoved = totalHistoryItemsCount.value;
      final history = historyMap.value;
      for (final trs in history.values) {
        trs.clear();
      }
      daysToSave = history.keys.toList();
    } else {
      final daysToRemoveFrom = historyDays.toList();

      final oldestDay = oldestDate?.toDaysSince1970();
      final newestDay = newestDate?.toDaysSince1970();

      if (oldestDay != null && newestDay == null) {
        daysToRemoveFrom.retainWhere((day) => day >= oldestDay);
      }
      if (oldestDay == null && newestDay != null) {
        daysToRemoveFrom.retainWhere((day) => day <= newestDay);
      }

      if (oldestDay != null && newestDay != null) {
        daysToRemoveFrom.retainWhere((day) => day >= oldestDay && day <= newestDay);
      }

      // -- will loop the whole days.
      /* if (oldestDay == null && newestDay == null) {} */

      final checkSources = sources.isNotEmpty;
      final history = historyMap.value;
      for (var d in daysToRemoveFrom) {
        final trs = history[d];
        if (trs != null) {
          if (checkSources) totalRemoved += trs.removeWhereWithDifference((twd) => sources.contains(twd.source));
          if (removeMultiSourceDuplicates) totalRemoved += _removeDuplicatesFromList(trs);
        }
      }
      daysToSave = daysToRemoveFrom;
    }

    if (totalRemoved > 0) {
      totalHistoryItemsCount.value -= totalRemoved;
      historyMap.refresh();
      updateMostPlayedPlaylist();
    }
    // -- saving even if nothing was removed, just in case its edited but `totalRemoved` uh
    await saveHistoryToStorage(daysToSave);

    return totalRemoved;
  }

  // this whole mess is to prevent duplicates caused by namida reporting listens to official yt.
  // after importing yt takeouts, there will be listen duplicates with time difference (namida listen date vs yt listen date)
  int _removeDuplicatesFromList(List<T> tracks) {
    if (tracks.isEmpty) return 0;

    const millisecondsToIgnore = 280 * 1000;
    final lengthBefore = tracks.length;
    final alrExistingMap = <int, List<(T, int)>>{};
    final indicesToRemove = <int>[];
    bool didReplace = false;
    bool isDuplicateOfExisting(T tr, (T, int) existingInfo) {
      final existing = existingInfo.$1;
      if (existing == tr) return true;
      final diffMS = (existing.dateAddedMS - tr.dateAddedMS).abs();
      if (diffMS >= millisecondsToIgnore) return false;

      final existingSub = mainItemToSubItem(existing);
      final trSub = mainItemToSubItem(tr);
      if (existingSub == trSub) {
        if (existing.sourceNull == tr.sourceNull) {
          return false;
        }
        // -- maybe its better to reverse these null checks, as null source means local,
        // -- which is most likely the actual source. but doing so will not work if T didnt save source
        // -- bcz the other source is already null, so it ends up removing nothing
        if (existing.sourceNull == null && tr.sourceNull != null) {
          tracks[existingInfo.$2] = tr; // replace the earlier track..
          didReplace = true;
          return true; // .. and remove current
        } else if (existing.sourceNull != null) {
          return true;
        }
        return false;
      }
      return false;
    }

    bool shouldRemove(T tr, int dateNormalized) {
      for (int bucket = dateNormalized - 1; bucket <= dateNormalized + 1; bucket++) {
        final alrExistingOnes = alrExistingMap[bucket];
        if (alrExistingOnes == null) continue;
        if (alrExistingOnes.any((existingInfo) => isDuplicateOfExisting(tr, existingInfo))) return true;
      }
      return false;
    }

    for (var i = 0; i < tracks.length; i++) {
      final tr = tracks[i];
      final dateNormalized = tr.dateAddedMS ~/ millisecondsToIgnore;
      if (shouldRemove(tr, dateNormalized)) {
        indicesToRemove.add(i);
      } else {
        alrExistingMap[dateNormalized] ??= [];
        alrExistingMap[dateNormalized]!.add((tr, i));
      }
    }
    indicesToRemove.reverseLoop((item) => tracks.removeAt(item));
    // -- the replacement can be up to [millisecondsToIgnore] away from the listen it replaced
    if (didReplace) _sortDayTracks(tracks);
    final lengthAfter = tracks.length;
    return lengthBefore - lengthAfter;
  }

  void _sortDayTracks(List<T> tracks) => tracks.sortByReverse((e) => e.dateAddedMS);

  /// Sorts each [historyMap]'s value by newest.
  ///
  /// Providing [daysToSort] will sort these entries only.
  void sortHistoryTracks([Iterable<int>? daysToSort]) {
    final map = historyMap.value;

    if (daysToSort != null) {
      for (final day in daysToSort.toSet()) {
        final trs = map[day];
        if (trs != null) {
          _sortDayTracks(trs);
        }
      }
    } else {
      map.forEach((key, value) {
        _sortDayTracks(value);
      });
    }
    historyMap.refresh();
  }

  Future<void> removeTracksFromHistory(Iterable<T> tracksWithDates) async {
    if (!isHistoryLoaded) await _historyLoadCompleter.future;
    if (_isIdle) await _idleCompleter.future;
    final daysToSave = <int>[];
    final map = historyMap.value;
    int totalRemoved = 0;

    for (var twd in tracksWithDates) {
      final day = twd.dateAddedMS.toDaysSince1970();
      final didRemove = map[day]?.remove(twd) ?? false;
      if (didRemove) {
        daysToSave.add(day);
        var subitem = mainItemToSubItem(twd);
        topTracksMapListens.value.removeElement(subitem, twd.dateAddedMS);
        latestUpdatedMostPlayedItem.value = subitem;
        totalRemoved++;
      }
    }

    if (totalRemoved > 0) {
      totalHistoryItemsCount.value -= totalRemoved;
      historyMap.refresh();
      updateTempMostPlayedPlaylist();
      await saveHistoryToStorage(daysToSave);
    }
  }

  Future<void> replaceTheseTracksInHistory(
    bool Function(T e) test,
    T Function(T old) newElement,
  ) async {
    if (!isHistoryLoaded) await _historyLoadCompleter.future;
    if (_isIdle) await _idleCompleter.future;
    final map = historyMap.value;
    final daysToSave = <int>{};
    for (final entry in map.entries) {
      final day = entry.key;
      final trs = entry.value;
      trs.replaceWhere(
        test,
        newElement,
        onMatch: () => daysToSave.add(day),
      );
    }
    int totalRemoved = 0;
    for (final day in daysToSave) {
      totalRemoved += _removeEqualItemsAtSameDate(map[day]!);
    }
    if (totalRemoved > 0) totalHistoryItemsCount.value -= totalRemoved;
    historyMap.refresh();
    updateMostPlayedPlaylist();
    await saveHistoryToStorage(daysToSave.toList());
  }

  /// a replaced item can become equal to another one listed at its date (ex: both copies of a listen moved to the same path).
  static int _removeEqualItemsAtSameDate<I extends ItemWithDate>(List<I> dayTracks) {
    final lengthBefore = dayTracks.length;
    int writeIndex = 0;
    int dateStartIndex = 0;
    for (int readIndex = 0; readIndex < lengthBefore; readIndex++) {
      final item = dayTracks[readIndex];
      final dateMS = item.dateAddedMS;
      if (writeIndex > 0 && dayTracks[writeIndex - 1].dateAddedMS != dateMS) dateStartIndex = writeIndex;
      bool isDuplicate = false;
      for (int i = dateStartIndex; i < writeIndex; i++) {
        if (dayTracks[i] == item) {
          isDuplicate = true;
          break;
        }
      }
      if (isDuplicate) continue;
      dayTracks[writeIndex] = item;
      writeIndex++;
    }
    dayTracks.length = writeIndex;
    return lengthBefore - writeIndex;
  }

  /// Most Played Playlist, relies totally on History Playlist.
  /// Sending [tracksWithDate] just adds it to the map and sort, it won't perform a re-lookup from history.
  void updateMostPlayedPlaylist([Iterable<T>? tracksWithDate]) {
    if (tracksWithDate != null) {
      for (var twd in tracksWithDate) {
        var subitem = mainItemToSubItem(twd);
        topTracksMapListens.value.addElement(subitem, twd.dateAddedMS);
        latestUpdatedMostPlayedItem.value = subitem;
      }
    } else {
      final Map<E, List<int>> tempMap = <E, List<int>>{};

      for (final t in historyTracks) {
        tempMap.addForce(mainItemToSubItem(t), t.dateAddedMS);
      }

      topTracksMapListens.value.assignAll(tempMap);

      onTopItemsMapModified?.call();
    }

    topTracksMapListens.refresh();
    updateTempMostPlayedPlaylist();
  }

  void updateTempMostPlayedPlaylist({
    DateRange? customDateRange,
    MostPlayedTimeRange? mptr,
    bool? isStartOfDay,
  }) {
    mptr ??= currentMostPlayedTimeRange.value;
    customDateRange ??= mostPlayedCustomDateRange.value;
    isStartOfDay ??= mostPlayedCustomIsStartOfDay.value;

    if (mptr == MostPlayedTimeRange.allTime) {
      topTracksMapListensTemp.value.clear();
    } else {
      final sortedEntries = getMostListensInTimeRange(
        mptr: mptr,
        isStartOfDay: isStartOfDay,
        customDate: customDateRange,
        mainItemToSubItem: mainItemToSubItem,
      );
      topTracksMapListensTemp.value = sortedEntries;
    }

    topTracksMapListens.refresh();
    topTracksMapListensTemp.refresh();
  }

  DateTime? resolveOldDate(MostPlayedTimeRange mptr, DateTime timeNow, bool? isStartOfDay, DateRange? customDate) {
    isStartOfDay ??= mostPlayedCustomIsStartOfDay.value;
    if (isStartOfDay) {
      return switch (mptr) {
        MostPlayedTimeRange.allTime => oldestTrack?.dateAddedMS.milliSecondsSinceEpoch,
        MostPlayedTimeRange.day => DateTime(timeNow.year, timeNow.month, timeNow.day),
        MostPlayedTimeRange.day3 => DateTime(timeNow.year, timeNow.month, timeNow.day - 2),
        MostPlayedTimeRange.week => DateTime(timeNow.year, timeNow.month, timeNow.day - 6),
        MostPlayedTimeRange.month => DateTime(timeNow.year, timeNow.month),
        MostPlayedTimeRange.month3 => DateTime(timeNow.year, timeNow.month - 2),
        MostPlayedTimeRange.month6 => DateTime(timeNow.year, timeNow.month - 5),
        MostPlayedTimeRange.year => DateTime(timeNow.year),
        MostPlayedTimeRange.custom => customDate?.oldest,
      };
    } else {
      return switch (mptr) {
        MostPlayedTimeRange.allTime => oldestTrack?.dateAddedMS.milliSecondsSinceEpoch,
        MostPlayedTimeRange.day => timeNow.subtract(const Duration(days: 1)),
        MostPlayedTimeRange.day3 => timeNow.subtract(const Duration(days: 3)),
        MostPlayedTimeRange.week => timeNow.subtract(const Duration(days: 7)),
        MostPlayedTimeRange.month => timeNow.subtract(const Duration(days: 30)),
        MostPlayedTimeRange.month3 => timeNow.subtract(const Duration(days: 30 * 3)),
        MostPlayedTimeRange.month6 => timeNow.subtract(const Duration(days: 30 * 6)),
        MostPlayedTimeRange.year => timeNow.subtract(const Duration(days: 365)),
        MostPlayedTimeRange.custom => customDate?.oldest,
      };
    }
  }

  ListensSortedMap<E2> getMostListensInTimeRange<E2>({
    required MostPlayedTimeRange mptr,
    required bool isStartOfDay,
    DateRange? customDate,
    required E2 Function(T item) mainItemToSubItem,
    DateTime? timeNow,
  }) {
    timeNow ??= DateTime.now();
    final topItems = ListensSortedMap<E2>();
    final oldDate = resolveOldDate(mptr, timeNow, isStartOfDay, customDate);
    final newDate = mptr == MostPlayedTimeRange.custom ? customDate?.newest : timeNow;
    if (oldDate == null || newDate == null) return topItems;

    final tempMap = <E2, List<int>>{};

    _loopListensBetween(oldDate, newDate, (dayTracks, startIndex, endIndex) {
      for (int i = startIndex; i < endIndex; i++) {
        final t = dayTracks[i];
        tempMap.addForce(mainItemToSubItem(t), t.dateAddedMS);
      }
    });

    topItems.assignAll(tempMap);
    return topItems;
  }

  List<T> generateTracksFromHistoryDates(DateTime? oldestDate, DateTime? newestDate, {bool removeDuplicates = true}) {
    if (oldestDate == null || newestDate == null) return [];

    final tracksAvailable = <T>[];

    _loopListensBetween(oldestDate, newestDate, (dayTracks, startIndex, endIndex) {
      final tracksInRange = dayTracks.getRange(startIndex, endIndex);
      tracksAvailable.addAll(tracksInRange);
    });

    if (removeDuplicates) {
      tracksAvailable.removeDuplicates(mainItemToSubItem);
    }

    return tracksAvailable;
  }

  void _loopListensBetween(DateTime oldest, DateTime newest, void Function(List<T> dayTracks, int startIndex, int endIndex) onDay) {
    final oldestMS = oldest.millisecondsSinceEpoch;
    final newestMS = newest.millisecondsSinceEpoch;
    final oldestDay = oldest.toDaysSince1970();
    final newestDay = newest.toDaysSince1970();

    for (final entry in historyMap.value.entries) {
      final day = entry.key;
      if (day > newestDay) continue;
      if (day < oldestDay) break;
      final dayTracks = entry.value;
      final startIndex = day == newestDay ? _firstIndexAtOrBefore(dayTracks, newestMS) : 0;
      final endIndex = day == oldestDay ? _firstIndexAtOrBefore(dayTracks, oldestMS - 1) : dayTracks.length;
      if (startIndex < endIndex) onDay(dayTracks, startIndex, endIndex);
    }
  }

  Future<void> saveHistoryToStorage([List<int>? daysToSave]) async {
    final map = historyMap.value;
    bool removedDay = false;
    Future<void> saveThisDay(int key, List<T> tracks) async {
      await File('$HISTORY_DIRECTORY$key.json').writeAsJsonAtomic(tracks.map((e) => itemToJson(e)).toList());
    }

    Future<void> deleteThisDay(int key) async {
      map.remove(key);
      removedDay = true;
      await File('$HISTORY_DIRECTORY$key.json').delete();
    }

    if (daysToSave != null) {
      daysToSave.removeDuplicates();
      for (final day in daysToSave) {
        final trs = map[day];
        try {
          if (trs == null) {
            printy('couldn\'t find [dayToSave] inside [historyMap]', isError: true);
            await deleteThisDay(day);
            continue;
          }
          if (trs.isEmpty) {
            await deleteThisDay(day);
          } else {
            await saveThisDay(day, trs);
          }
        } catch (_) {
          continue;
        }
      }
    } else {
      map.forEach((key, value) async {
        await saveThisDay(key, value);
      });
    }
    if (removedDay) modifiedDays.refresh();
  }

  Future<void> prepareHistoryFile() async {
    final shouldRepairDays = !didRepairHistoryDays;
    final res = await prepareAllHistoryFilesFunction(HISTORY_DIRECTORY, repairDays: shouldRepairDays);
    historyMap.value = res.historyMap;
    topTracksMapListens.value = res.topItems;
    totalHistoryItemsCount.value = res.totalItemsCount;
    modifiedDays.refresh();
    onTopItemsMapModified?.call();
    updateTempMostPlayedPlaylist();
    _historyLoadCompleter.completeIfWasnt(true);
    if (shouldRepairDays) onHistoryDaysRepaired();
  }

  /// Indicates wether the history should add items to the map normally.
  ///
  /// You should set this to true while modifying a copy of the history,
  /// and then setting it to false to re-add items that were waiting
  Future<void> setIdleStatus(bool idle) async {
    // -- wait if was still loading
    await _historyLoadCompleter.future;

    if (idle) {
      if (_isIdle) return; // -- a new completer would orphan the current waiters
      _isIdle = true;
      _idleCompleter = Completer<bool>();
    } else {
      _isIdle = false;
      _idleCompleter.completeIfWasnt(true);
    }
  }

  bool _isIdle = false;

  bool get isLoadingHistory => totalHistoryItemsCount.value == -1;
  bool get isLoadingHistoryR => totalHistoryItemsCount.valueR == -1;

  final _historyLoadCompleter = Completer<bool>();
  var _idleCompleter = Completer<bool>();
  Future<bool> get waitForHistoryAndMostPlayedLoad => _historyLoadCompleter.future;
  bool get isHistoryLoaded => _historyLoadCompleter.isCompleted;
}

extension<T> on Completer<T> {
  void completeIfWasnt(FutureOr<T> value) {
    if (isCompleted == false) complete(value);
  }
}
