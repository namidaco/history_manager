// by claude
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dart_extensions/dart_extensions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:history_manager/history_manager.dart';
import 'package:nampack/reactive/reactive.dart';

class _TestHistory with HistoryManager<_Listen, String> {
  final String _directoryPath;
  _TestHistory(Directory dir) : _directoryPath = '${dir.path}${Platform.pathSeparator}';

  @override
  // ignore: non_constant_identifier_names
  String get HISTORY_DIRECTORY => _directoryPath;

  @override
  final currentMostPlayedTimeRange = MostPlayedTimeRange.allTime.obs;

  @override
  final mostPlayedCustomDateRange = DateRange.dummy().obs;

  @override
  final mostPlayedCustomIsStartOfDay = true.obs;

  @override
  final Rx<HistoryItemsGrouping> itemsGrouping = HistoryItemsGrouping.none.obs;

  int subItemReads = 0;

  @override
  String mainItemToSubItem(_Listen item) {
    subItemReads++;
    return item.id;
  }

  @override
  Map<String, dynamic> itemToJson(_Listen item) => item.toJson();

  @override
  double daysToSectionExtent(List<int> days) => 0.0;

  @override
  bool didRepairHistoryDays = true;

  @override
  void onHistoryDaysRepaired() => didRepairHistoryDays = true;

  @override
  Future<HistoryPrepareInfo<_Listen, String>> prepareAllHistoryFilesFunction(String directoryPath, {bool repairDays = false}) async {
    final map = SplayTreeMap<int, List<_Listen>>((date1, date2) => date2.compareTo(date1));
    final tempMapTopItems = <String, List<int>>{};
    int totalCount = 0;
    for (final f in Directory(directoryPath).listSync()) {
      if (f is! File) continue;
      final listens = _readListensFile(f);
      for (final l in listens) {
        tempMapTopItems.addForce(l.id, l.dateAddedMS);
      }
      map[_dayOfFile(f)] = listens;
      totalCount += listens.length;
    }
    final topItems = ListensSortedMap<String>();
    topItems.assignAll(tempMapTopItems);
    return HistoryPrepareInfo(historyMap: map, topItems: topItems, totalItemsCount: totalCount);
  }
}

class _Listen with ItemWithDate {
  static int dateReads = 0;

  final String id;
  final int _dateAddedMS;
  @override
  final TrackSource? sourceNull;

  const _Listen(this.id, this._dateAddedMS, [this.sourceNull]);

  @override
  int get dateAddedMS {
    dateReads++;
    return _dateAddedMS;
  }

  factory _Listen.fromJson(Map<String, dynamic> json) {
    final sourceName = json['source'] as String?;
    final source = sourceName == null ? null : TrackSource.values.byName(sourceName);
    return _Listen(json['id'] as String, json['date'] as int, source);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': dateAddedMS,
        if (sourceNull != null) 'source': sourceNull!.name,
      };

  @override
  bool operator ==(Object other) => other is _Listen && other.id == id && other.dateAddedMS == dateAddedMS && other.sourceNull == sourceNull;

  @override
  int get hashCode => Object.hash(id, dateAddedMS, sourceNull);

  @override
  String toString() {
    final date = DateTime.fromMillisecondsSinceEpoch(dateAddedMS);
    return '$id@$date ${sourceNull?.name ?? ''}';
  }
}

int _ms(int year, int month, int day, [int hour = 0, int minute = 0, int second = 0]) => DateTime(year, month, day, hour, minute, second).millisecondsSinceEpoch;

int _dayOf(int year, int month, int day) => DateTime(year, month, day).toDaysSince1970();

File _dayFile(Directory dir, int day) => File('${dir.path}${Platform.pathSeparator}$day.json');

int _dayOfFile(File file) {
  final filename = file.uri.pathSegments.last;
  return int.parse(filename.split('.').first);
}

List<_Listen> _readListensFile(File file) {
  final json = jsonDecode(file.readAsStringSync()) as List;
  return json.map((e) => _Listen.fromJson(e as Map<String, dynamic>)).toList();
}

List<_Listen> _readDay(Directory dir, int day) => _readListensFile(_dayFile(dir, day));

Set<int> _dayFiles(Directory dir) => dir.listSync().whereType<File>().map(_dayOfFile).toSet();

void _writeListens(Directory dir, List<_Listen> listens) {
  final byDay = <int, List<_Listen>>{};
  for (final l in listens) {
    byDay.addForce(l.dateAddedMS.toDaysSince1970(), l);
  }
  for (final e in byDay.entries) {
    final dayListens = e.value..sort((a, b) => b.dateAddedMS.compareTo(a.dateAddedMS));
    final json = jsonEncode(dayListens.map((l) => l.toJson()).toList());
    _dayFile(dir, e.key).writeAsStringSync(json);
  }
}

Future<_TestHistory> _loadedHistory(Directory dir) async {
  final history = _TestHistory(dir);
  await history.prepareHistoryFile();
  return history;
}

SplayTreeMap<int, List<_Listen>> _copyOfHistory(SplayTreeMap<int, List<_Listen>> map) {
  final copy = SplayTreeMap<int, List<_Listen>>((date1, date2) => date2.compareTo(date1));
  for (final e in map.entries) {
    copy[e.key] = List.of(e.value);
  }
  return copy;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('history_manager_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('load and idle gating', () {
    test('a listen added before the load is applied after it and saved', () async {
      final loaded = _Listen('a', _ms(2026, 3, 15, 9));
      _writeListens(dir, [loaded]);
      final history = _TestHistory(dir);
      final added = _Listen('b', _ms(2026, 3, 15, 11));

      final pendingAdd = history.addTracksToHistory([added]);
      await history.prepareHistoryFile();
      await pendingAdd;

      final day = _dayOf(2026, 3, 15);
      expect(history.historyMap.value[day], [added, loaded]);
      expect(_readDay(dir, day), [added, loaded]);
      expect(history.totalHistoryItemsCount.value, 2);
      expect(history.topTracksMapListens.value['b'], [added.dateAddedMS]);
    });

    test('a listen added while idle waits, then lands once idle ends, and later listens do not wait', () async {
      final history = await _loadedHistory(dir);
      await history.setIdleStatus(true);

      final waiting = _Listen('a', _ms(2026, 3, 15, 9));
      final pendingAdd = history.addTracksToHistory([waiting]);
      await pumpEventQueue();
      expect(history.historyTracks, isEmpty);

      await history.setIdleStatus(false);
      await pumpEventQueue();
      expect(history.historyTracks, [waiting]);
      await pendingAdd;
      expect(_readDay(dir, _dayOf(2026, 3, 15)), [waiting]);

      final later = _Listen('b', _ms(2026, 3, 15, 10));
      final laterAdd = history.addTracksToHistory([later]);
      expect(history.historyTracks, contains(later));
      await laterAdd;
    });

    test('preparing the history again does not complete the load twice', () async {
      _writeListens(dir, [_Listen('a', _ms(2026, 3, 15, 9))]);
      final history = await _loadedHistory(dir);

      await history.prepareHistoryFile();

      expect(history.isHistoryLoaded, isTrue);
      expect(history.totalHistoryItemsCount.value, 1);
    });

    test('going idle twice then ending idle once releases every waiting listen', () async {
      final history = await _loadedHistory(dir);
      final first = _Listen('a', _ms(2026, 3, 15, 9));
      final second = _Listen('b', _ms(2026, 3, 15, 10));

      await history.setIdleStatus(true);
      final firstAdd = history.addTracksToHistory([first]);
      await history.setIdleStatus(true);
      final secondAdd = history.addTracksToHistory([second]);
      await history.setIdleStatus(false);
      await pumpEventQueue();

      expect(history.historyTracks, unorderedEquals([first, second]));
      await Future.wait([firstAdd, secondAdd]);
    });

    group('writers wait for idle and apply to the history that replaced the map', () {
      final kept = _Listen('kept', _ms(2026, 3, 15, 8));
      final target = _Listen('target', _ms(2026, 3, 15, 9), TrackSource.lastfm);
      final imported = _Listen('imported', _ms(2026, 3, 15, 10), TrackSource.youtube);
      final day = _dayOf(2026, 3, 15);

      Future<_TestHistory> runWhileImporting(Future<void> Function(_TestHistory history) writer) async {
        _writeListens(dir, [kept, target]);
        final history = await _loadedHistory(dir);
        await history.setIdleStatus(true);
        final importedHistory = _copyOfHistory(history.historyMap.value);
        importedHistory[day]!.insert(0, imported);

        final pendingWrite = writer(history);
        await pumpEventQueue();
        history.historyMap.value = importedHistory;
        history.totalHistoryItemsCount.value += 1;
        await history.setIdleStatus(false);
        await pendingWrite;
        return history;
      }

      test('removeTracksFromHistory', () async {
        final history = await runWhileImporting((history) => history.removeTracksFromHistory([target]));

        expect(history.historyMap.value[day], [imported, kept]);
        expect(_readDay(dir, day), [imported, kept]);
        expect(history.totalHistoryItemsCount.value, 2);
      });

      test('removeSourcesTracksFromHistory', () async {
        final history = await runWhileImporting((history) => history.removeSourcesTracksFromHistory([TrackSource.lastfm]));

        expect(history.historyMap.value[day], [imported, kept]);
        expect(_readDay(dir, day), [imported, kept]);
      });

      test('replaceTheseTracksInHistory', () async {
        final replacement = _Listen('replacement', target.dateAddedMS, TrackSource.lastfm);
        final history = await runWhileImporting((history) => history.replaceTheseTracksInHistory((e) => e == target, (old) => replacement));

        expect(history.historyMap.value[day], [imported, replacement, kept]);
        expect(_readDay(dir, day), [imported, replacement, kept]);
      });
    });
  });

  group('removeSourcesTracksFromHistory', () {
    test('removing every source with no dates deletes the day files', () async {
      _writeListens(dir, [
        _Listen('a', _ms(2026, 3, 14, 9)),
        _Listen('b', _ms(2026, 3, 15, 9), TrackSource.lastfm),
        _Listen('c', _ms(2026, 3, 15, 10), TrackSource.youtube),
      ]);
      final history = await _loadedHistory(dir);

      final removed = await history.removeSourcesTracksFromHistory([...TrackSource.values]);

      expect(removed, 3);
      expect(history.historyMap.value, isEmpty);
      expect(history.totalHistoryItemsCount.value, 0);
      expect(history.topTracksMapListens.value.length, 0);
      expect(_dayFiles(dir), isEmpty);
      final reloaded = await _loadedHistory(dir);
      expect(reloaded.historyMap.value, isEmpty);
    });

    test('removing one source between dates only removes its listens inside the inclusive day bounds', () async {
      final lastfmBefore = _Listen('a', _ms(2026, 3, 1, 12), TrackSource.lastfm);
      final lastfmFirstDay = _Listen('b', _ms(2026, 3, 2, 9), TrackSource.lastfm);
      final localFirstDay = _Listen('c', _ms(2026, 3, 2, 10));
      final lastfmLastDay = _Listen('d', _ms(2026, 3, 3, 23), TrackSource.lastfm);
      final localAfter = _Listen('e', _ms(2026, 3, 4, 9));
      _writeListens(dir, [lastfmBefore, lastfmFirstDay, localFirstDay, lastfmLastDay, localAfter]);
      final history = await _loadedHistory(dir);

      final removed = await history.removeSourcesTracksFromHistory(
        [TrackSource.lastfm],
        oldestDate: DateTime(2026, 3, 2, 15),
        newestDate: DateTime(2026, 3, 3),
      );

      expect(removed, 2);
      expect(history.historyTracks.toList(), [localAfter, localFirstDay, lastfmBefore]);
      expect(history.totalHistoryItemsCount.value, 3);
      expect(_dayFiles(dir), {_dayOf(2026, 3, 1), _dayOf(2026, 3, 2), _dayOf(2026, 3, 4)});
      expect(_readDay(dir, _dayOf(2026, 3, 2)), [localFirstDay]);
      expect(history.topTracksMapListens.value['b'], isNull);
      expect(history.topTracksMapListens.value['d'], isNull);
    });
  });

  test('adding older listens keeps the day newest first, in memory and on disk', () async {
    final noon = _Listen('a', _ms(2026, 3, 15, 12));
    final morning = _Listen('b', _ms(2026, 3, 15, 8));
    _writeListens(dir, [noon, morning]);
    final history = await _loadedHistory(dir);
    final ten = _Listen('c', _ms(2026, 3, 15, 10));
    final seven = _Listen('d', _ms(2026, 3, 15, 7));
    final afternoon = _Listen('e', _ms(2026, 3, 15, 13));

    await history.addTracksToHistory([ten, seven, afternoon]);

    final day = _dayOf(2026, 3, 15);
    final expected = [afternoon, noon, ten, morning, seven];
    expect(history.historyMap.value[day], expected);
    expect(_readDay(dir, day), expected);
    expect(history.totalHistoryItemsCount.value, 5);
  });

  test('removing a listen updates the time range most played', () async {
    final nowMS = DateTime.now().millisecondsSinceEpoch;
    final removed = _Listen('removed', nowMS - const Duration(hours: 2).inMilliseconds);
    final kept = _Listen('kept', nowMS - const Duration(hours: 1).inMilliseconds);
    _writeListens(dir, [removed, kept]);
    final history = _TestHistory(dir);
    history.currentMostPlayedTimeRange.value = MostPlayedTimeRange.week;
    history.mostPlayedCustomIsStartOfDay.value = false;
    await history.prepareHistoryFile();
    expect(history.topTracksMapListensTemp.value.keysSortedByValue.toSet(), {'removed', 'kept'});

    await history.removeTracksFromHistory([removed]);

    expect(history.topTracksMapListensTemp.value.keysSortedByValue.toList(), ['kept']);
    expect(history.topTracksMapListens.value['removed'], isNull);
  });

  group('removeDuplicatedItems', () {
    final bucketBoundaryMS = (_ms(2026, 3, 15, 12) ~/ 280000 + 1) * 280000;
    final day = bucketBoundaryMS.toDaysSince1970();

    Future<_TestHistory> historyWith(List<_Listen> listens) async {
      final history = await _loadedHistory(dir);
      history.addTracksToHistoryOnly(listens);
      return history;
    }

    test('a local listen and its import straddling a bucket boundary collapse into one', () async {
      final history = await historyWith([
        _Listen('a', bucketBoundaryMS - 15000),
        _Listen('a', bucketBoundaryMS + 15000, TrackSource.youtube),
      ]);

      final removed = history.removeDuplicatedItems([day]);

      expect(removed, 1);
      expect(history.historyMap.value[day], hasLength(1));
      expect(history.totalHistoryItemsCount.value, 1);
    });

    test('listens of different sources further apart than the window stay', () async {
      final history = await historyWith([
        _Listen('a', bucketBoundaryMS - 150000),
        _Listen('a', bucketBoundaryMS + 150000, TrackSource.youtube),
      ]);

      expect(history.removeDuplicatedItems([day]), 0);
      expect(history.historyMap.value[day], hasLength(2));
    });

    test('two local listens of the same item stay', () async {
      final history = await historyWith([
        _Listen('a', bucketBoundaryMS - 50000),
        _Listen('a', bucketBoundaryMS + 50000),
      ]);

      expect(history.removeDuplicatedItems([day]), 0);
      expect(history.historyMap.value[day], hasLength(2));
    });

    test('an exact duplicate is removed', () async {
      final listen = _Listen('a', bucketBoundaryMS + 1000, TrackSource.lastfm);
      final history = await historyWith([listen, listen]);

      expect(history.removeDuplicatedItems([day]), 1);
      expect(history.historyMap.value[day], [listen]);
      expect(history.totalHistoryItemsCount.value, 1);
    });

    test('an empty day list removes nothing, no list checks every day', () async {
      final history = await historyWith([
        _Listen('a', bucketBoundaryMS - 15000),
        _Listen('a', bucketBoundaryMS + 15000, TrackSource.youtube),
      ]);

      expect(history.removeDuplicatedItems([]), 0);
      expect(history.historyMap.value[day], hasLength(2));
      expect(history.removeDuplicatedItems(), 1);
      expect(history.historyMap.value[day], hasLength(1));
    });

    test('a day listed once per added listen is deduped and sorted once', () async {
      final history = await historyWith([
        _Listen('a', bucketBoundaryMS - 3600000),
        _Listen('b', bucketBoundaryMS + 3600000),
      ]);
      int dateReadsOf(void Function() run) {
        _Listen.dateReads = 0;
        run();
        return _Listen.dateReads;
      }

      final dayPerListen = List.filled(50, day);
      expect(dateReadsOf(() => history.removeDuplicatedItems(dayPerListen)), dateReadsOf(() => history.removeDuplicatedItems([day])));
      expect(dateReadsOf(() => history.sortHistoryTracks(dayPerListen)), dateReadsOf(() => history.sortHistoryTracks([day])));
    });

    test('a duplicate replacing an earlier listen keeps the day sorted, so ranges still find every listen', () async {
      final localA = _Listen('a', _ms(2026, 3, 15, 10, 4));
      final b = _Listen('b', _ms(2026, 3, 15, 10, 2));
      final importedA = _Listen('a', _ms(2026, 3, 15, 10, 1), TrackSource.youtube);
      _writeListens(dir, [localA, b, importedA]);
      final history = await _loadedHistory(dir);

      final removed = await history.removeSourcesTracksFromHistory([], removeMultiSourceDuplicates: true);

      final listensDay = _dayOf(2026, 3, 15);
      expect(removed, 1);
      expect(history.historyMap.value[listensDay], [b, importedA]);
      expect(_readDay(dir, listensDay), [b, importedA]);
      expect(history.generateTracksFromHistoryDates(DateTime(2026, 3, 15, 10, 2), DateTime(2026, 3, 15, 23)), [b]);
    });
  });

  group('time ranges', () {
    final timeNow = DateTime(2026, 3, 15, 10);

    test('resolveOldDate gives the start of each range in day and clock modes', () async {
      final oldest = _Listen('old', _ms(2025, 6, 1, 18));
      _writeListens(dir, [oldest, _Listen('new', _ms(2026, 3, 15, 9))]);
      final history = await _loadedHistory(dir);
      final customDate = DateRange(oldest: DateTime(2026, 2, 1), newest: DateTime(2026, 2, 10));

      expect(history.resolveOldDate(MostPlayedTimeRange.day, timeNow, true, null), DateTime(2026, 3, 15));
      expect(history.resolveOldDate(MostPlayedTimeRange.day, timeNow, false, null), DateTime(2026, 3, 14, 10));
      expect(history.resolveOldDate(MostPlayedTimeRange.week, timeNow, true, null), DateTime(2026, 3, 9));
      expect(history.resolveOldDate(MostPlayedTimeRange.allTime, timeNow, true, null), DateTime.fromMillisecondsSinceEpoch(oldest.dateAddedMS));
      expect(history.resolveOldDate(MostPlayedTimeRange.custom, timeNow, false, customDate), customDate.oldest);

      final january = DateTime(2026, 1, 20, 10);
      expect(history.resolveOldDate(MostPlayedTimeRange.month3, january, true, null), DateTime(2025, 11));
      expect(history.resolveOldDate(MostPlayedTimeRange.month6, january, true, null), DateTime(2025, 8));
    });

    test('a clock based day starts 24 hours before now', () async {
      _writeListens(dir, [
        _Listen('tooOld', _ms(2026, 3, 14, 0, 0, 1)),
        _Listen('yesterday', _ms(2026, 3, 14, 11)),
        _Listen('today', _ms(2026, 3, 15, 9)),
        _Listen('today', _ms(2026, 3, 15, 9, 30)),
      ]);
      final history = await _loadedHistory(dir);

      final top = history.getMostListensInTimeRange(
        mptr: MostPlayedTimeRange.day,
        isStartOfDay: false,
        mainItemToSubItem: history.mainItemToSubItem,
        timeNow: timeNow,
      );

      expect(top.keysSortedByValue.toList(), ['today', 'yesterday']);
      expect(top['today'], [_ms(2026, 3, 15, 9), _ms(2026, 3, 15, 9, 30)]);
    });

    test('a start of day range covers today only', () async {
      _writeListens(dir, [
        _Listen('yesterday', _ms(2026, 3, 14, 23)),
        _Listen('today', _ms(2026, 3, 15, 0, 5)),
      ]);
      final history = await _loadedHistory(dir);

      final top = history.getMostListensInTimeRange(
        mptr: MostPlayedTimeRange.day,
        isStartOfDay: true,
        mainItemToSubItem: history.mainItemToSubItem,
        timeNow: timeNow,
      );

      expect(top.keysSortedByValue.toList(), ['today']);
    });

    ListensSortedMap<String> topIn(_TestHistory history, DateRange range) => history.getMostListensInTimeRange(
          mptr: MostPlayedTimeRange.custom,
          isStartOfDay: true,
          customDate: range,
          mainItemToSubItem: history.mainItemToSubItem,
          timeNow: timeNow,
        );

    test('a custom range counts only the listens between its two instants', () async {
      final oldest = DateTime(2026, 3, 1, 15);
      final newest = DateTime(2026, 3, 5, 9, 30);
      final oldestMS = oldest.millisecondsSinceEpoch;
      final newestMS = newest.millisecondsSinceEpoch;
      _writeListens(dir, [
        _Listen('morningOfOldest', _ms(2026, 3, 1, 8)),
        _Listen('beforeOldest', oldestMS - 1),
        _Listen('atOldest', oldestMS),
        _Listen('eveningOfOldest', _ms(2026, 3, 1, 22)),
        _Listen('middleDay', _ms(2026, 3, 3, 12)),
        _Listen('earlyOfNewest', _ms(2026, 3, 5, 1)),
        _Listen('atNewest', newestMS),
        _Listen('afterNewest', newestMS + 1),
        _Listen('nightOfNewest', _ms(2026, 3, 5, 23)),
      ]);
      final history = await _loadedHistory(dir);

      const inRange = {'atOldest', 'eveningOfOldest', 'middleDay', 'earlyOfNewest', 'atNewest'};
      final top = topIn(history, DateRange(oldest: oldest, newest: newest));
      expect(top.keysSortedByValue.toSet(), inRange);
      final generated = history.generateTracksFromHistoryDates(oldest, newest);
      expect(generated.map((e) => e.id).toSet(), inRange);
    });

    test('a range inside one day is cut at both instants, a reversed one has nothing', () async {
      final listens = [8, 9, 10, 11, 12, 13].map((hour) => _Listen('h$hour', _ms(2026, 3, 15, hour))).toList();
      _writeListens(dir, listens);
      final history = await _loadedHistory(dir);
      final from = DateTime(2026, 3, 15, 9, 30);
      final to = DateTime(2026, 3, 15, 12);

      expect(topIn(history, DateRange(oldest: from, newest: to)).keysSortedByValue.toSet(), {'h10', 'h11', 'h12'});
      expect(history.generateTracksFromHistoryDates(from, to).map((e) => e.id).toList(), ['h12', 'h11', 'h10']);
      expect(topIn(history, DateRange(oldest: to, newest: from)).length, 0);
      expect(history.generateTracksFromHistoryDates(to, from), isEmpty);
    });

    test('picked days cover the first and the last day fully, a single day too', () async {
      _writeListens(dir, [
        _Listen('before', _ms(2026, 2, 28, 23, 59, 59) + 999),
        _Listen('firstDay', _ms(2026, 3, 1)),
        _Listen('lastDay', _ms(2026, 3, 5, 23, 59, 59) + 999),
        _Listen('after', _ms(2026, 3, 6)),
      ]);
      final history = await _loadedHistory(dir);

      final days = DateRange.wholeDays(oldest: DateTime(2026, 3, 1, 18), newest: DateTime(2026, 3, 5));
      expect(topIn(history, days).keysSortedByValue.toSet(), {'firstDay', 'lastDay'});
      expect(days.toDuration(), DateTime(2026, 3, 6).difference(DateTime(2026, 3, 1)));

      final singleDay = DateRange.wholeDays(oldest: DateTime(2026, 3, 5), newest: DateTime(2026, 3, 5));
      expect(topIn(history, singleDay).keysSortedByValue.toList(), ['lastDay']);
      expect(singleDay.toDuration(), DateTime(2026, 3, 6).difference(DateTime(2026, 3, 5)));
    });

    test('back to back ranges of one duration never share a listen', () async {
      const step = Duration(days: 1);
      final firstStart = DateTime(2026, 3, 1);
      final secondStart = firstStart.add(step);
      final secondStartMS = secondStart.millisecondsSinceEpoch;
      _writeListens(dir, [
        _Listen('endOfFirst', secondStartMS - 1),
        _Listen('startOfSecond', secondStartMS),
      ]);
      final history = await _loadedHistory(dir);

      final first = DateRange.ofDuration(oldest: firstStart, duration: step);
      final second = DateRange.ofDuration(oldest: secondStart, duration: step);
      expect(topIn(history, first).keysSortedByValue.toList(), ['endOfFirst']);
      expect(topIn(history, second).keysSortedByValue.toList(), ['startOfSecond']);
      expect(first.toDuration(), step);
    });

    test('a range of one instant still lasts a day, and day counts are whole days', () {
      final instant = DateTime(2026, 3, 15);
      final sameInstant = DateRange(oldest: instant, newest: instant);
      expect(sameInstant.toDurationSafe(), const Duration(days: 1));
      expect(sameInstant.toDaysSafe(), 1);

      final hourShortOfAWeek = DateRange.ofDuration(oldest: instant, duration: const Duration(days: 7, hours: -1));
      expect(hourShortOfAWeek.toDaysSafe(), 7);
      final march = DateRange.wholeDays(oldest: DateTime(2026, 3, 1), newest: DateTime(2026, 3, 31));
      expect(march.toDaysSafe(), 31);
    });

    test('history years include every year between the oldest and newest listens', () async {
      final history = _TestHistory(dir);
      await history.prepareHistoryFile();
      expect(history.getHistoryYears(), isEmpty);

      _writeListens(dir, [
        _Listen('a', _ms(2024, 12, 31, 23)),
        _Listen('b', _ms(2026, 1, 1, 0, 30)),
      ]);
      await history.prepareHistoryFile();
      expect(history.getHistoryYears(), [2026, 2025, 2024]);
    });

    test('a history with only unknown dates has no years, and the list can still be edited', () async {
      _writeListens(dir, const [_Listen('a', 0), _Listen('b', 5000)]);
      final history = await _loadedHistory(dir);

      final years = history.getHistoryYears();
      expect(years, isEmpty);
      expect(() => years.remove(1970), returnsNormally);
    });

    test('days since 1970 map back to the local midnight of the same day', () {
      for (final date in [DateTime(2026, 1, 1, 0, 30), DateTime(2026, 3, 29, 12), DateTime(2026, 4, 24, 23, 59), DateTime(2026, 10, 25, 1), DateTime(2026, 12, 31, 23, 30)]) {
        final day = date.millisecondsSinceEpoch.toDaysSince1970();
        expect(HistoryManager.daysSince1970ToDate(day), DateTime(date.year, date.month, date.day));
      }
    });
  });

  group('day rows', () {
    int at(int day, int minute) => _ms(2026, 3, day, 0, minute);
    int dayKey(int day) => _dayOf(2026, 3, day);

    const groupings = [HistoryItemsGrouping.successive, HistoryItemsGrouping.sameDay];

    Future<_TestHistory> loadedGroupedHistory(HistoryItemsGrouping grouping) async {
      final history = await _loadedHistory(dir);
      history.itemsGrouping.value = grouping;
      return history;
    }

    List<List<int>> expectedRowsOf(List<_Listen> dayItems, HistoryItemsGrouping grouping) {
      final rows = <List<int>>[];
      final latestRowOfId = <String, List<int>>{};
      for (int i = 0; i < dayItems.length; i++) {
        final id = dayItems[i].id;
        final isNewRow = switch (grouping) {
          HistoryItemsGrouping.none => true,
          HistoryItemsGrouping.successive => i == 0 || id != dayItems[i - 1].id,
          HistoryItemsGrouping.sameDay => !latestRowOfId.containsKey(id),
        };
        if (isNewRow) {
          final row = <int>[];
          rows.add(row);
          latestRowOfId[id] = row;
        }
        latestRowOfId[id]!.add(i);
      }
      return rows;
    }

    void expectRowsMatchFreshCount(_TestHistory history, String reason) {
      final grouping = history.itemsGrouping.value;
      history.historyMap.value.forEach((day, dayItems) {
        final expectedRows = expectedRowsOf(dayItems, grouping);
        final rows = history.dayRows;
        expect(rows.countOf(day, dayItems), expectedRows.length, reason: reason);
        for (int row = 0; row < expectedRows.length; row++) {
          final rowItems = expectedRows[row];
          expect(rows.itemIndexOf(day, dayItems, row), rowItems.first, reason: reason);
          expect(rows.itemsCountOf(day, dayItems, row), rowItems.length, reason: reason);
          for (final i in rowItems) {
            expect(rows.rowIndexOf(day, dayItems, i), row, reason: reason);
          }
        }
        expect(rows.rowIndexOf(day, dayItems, -1), -1, reason: reason);
      });
    }

    test('ungrouped rows are the items themselves', () async {
      final history = await _loadedHistory(dir);
      await history.addTracksToHistory(List.generate(5, (i) => _Listen('a', at(1, i))));
      final day = dayKey(1);
      final dayItems = history.historyMap.value[day]!;
      final rows = history.dayRows;
      expect(rows.countOf(day, dayItems), 5);
      for (int i = 0; i < 5; i++) {
        expect(rows.itemIndexOf(day, dayItems, i), i);
        expect(rows.rowIndexOf(day, dayItems, i), i);
        expect(rows.itemsCountOf(day, dayItems, i), 1);
      }
    });

    final mixedListens = [
      _Listen('a', at(1, 10)),
      _Listen('a', at(1, 20)),
      _Listen('b', at(1, 30)),
      _Listen('a', at(1, 40)),
      _Listen('a', at(2, 10)),
    ];

    test('successive listens of a day are one row showing the newest, other days stay apart', () async {
      final history = await loadedGroupedHistory(HistoryItemsGrouping.successive);
      await history.addTracksToHistory(mixedListens);
      final day = dayKey(1);
      final dayItems = history.historyMap.value[day]!;
      final rows = history.dayRows;
      expect(rows.countOf(day, dayItems), 3);
      final shown = List.generate(3, (row) => dayItems[rows.itemIndexOf(day, dayItems, row)].dateAddedMS);
      expect(shown, [at(1, 40), at(1, 30), at(1, 20)]);
      expect(List.generate(3, (row) => rows.itemsCountOf(day, dayItems, row)), [1, 1, 2]);
      expect(rows.countOf(dayKey(2), history.historyMap.value[dayKey(2)]!), 1);
    });

    test('all listens of an item in a day are one row showing the newest, other days stay apart', () async {
      final history = await loadedGroupedHistory(HistoryItemsGrouping.sameDay);
      await history.addTracksToHistory(mixedListens);
      final day = dayKey(1);
      final dayItems = history.historyMap.value[day]!;
      final rows = history.dayRows;
      expect(rows.countOf(day, dayItems), 2);
      final shown = List.generate(2, (row) => dayItems[rows.itemIndexOf(day, dayItems, row)].dateAddedMS);
      expect(shown, [at(1, 40), at(1, 30)]);
      expect(List.generate(2, (row) => rows.itemsCountOf(day, dayItems, row)), [3, 1]);
      expect(List.generate(4, (i) => rows.rowIndexOf(day, dayItems, i)), [0, 1, 0, 0]);
      expect(rows.countOf(dayKey(2), history.historyMap.value[dayKey(2)]!), 1);
    });

    for (final grouping in groupings) {
      test('a new listen recounts its own day only, and nothing is recounted without changes, $grouping', () async {
        final history = await loadedGroupedHistory(grouping);
        for (int day = 1; day <= 20; day++) {
          await history.addTracksToHistory(List.generate(50, (i) => _Listen('${i ~/ 3}', at(day, i))));
        }

        int countReads() {
          history.subItemReads = 0;
          history.historyMap.value.forEach((day, dayItems) => history.dayRows.countOf(day, dayItems));
          return history.subItemReads;
        }

        expect(countReads(), 20 * 50, reason: 'first use');
        expect(countReads(), 0);
        await history.addTracksToHistory([_Listen('x', at(7, 59))]);
        expect(countReads(), 51);
        expect(countReads(), 0);

        await history.removeTracksFromHistory([_Listen('x', at(7, 59))]);
        expect(countReads(), 20 * 50);
      });

      test('same length edits are noticed, $grouping', () async {
        final history = await loadedGroupedHistory(grouping);
        await history.addTracksToHistory([_Listen('a', at(1, 10)), _Listen('b', at(1, 20)), _Listen('a', at(1, 30))]);
        expectRowsMatchFreshCount(history, 'before');

        await history.replaceTheseTracksInHistory((e) => e.id == 'b', (old) => _Listen('a', old.dateAddedMS));
        expect(history.dayRows.countOf(dayKey(1), history.historyMap.value[dayKey(1)]!), 1);
        expectRowsMatchFreshCount(history, 'replace');

        await history.removeTracksFromHistory([_Listen('a', at(1, 20))]);
        await history.addTracksToHistory([_Listen('c', at(1, 25))]);
        expectRowsMatchFreshCount(history, 'removed then added');
      });

      test('random edits always match a fresh count, $grouping', () async {
        final random = Random(7);
        final history = await loadedGroupedHistory(grouping);
        _Listen randomListen() => _Listen('${random.nextInt(3)}', at(1 + random.nextInt(6), random.nextInt(59)));

        for (int step = 0; step < 600; step++) {
          final edit = random.nextInt(7);
          final all = history.historyTracks.toList();
          switch (edit) {
            case 0 || 1:
              await history.addTracksToHistory([randomListen()]);
            case 2:
              final listens = List.generate(5, (_) => randomListen());
              await history.addTracksToHistoryImportPreventDuplicates(listens);
            case 3:
              if (all.isNotEmpty) await history.removeTracksFromHistory([all[random.nextInt(all.length)]]);
            case 4:
              final from = '${random.nextInt(3)}';
              final to = '${random.nextInt(3)}';
              final day = dayKey(1 + random.nextInt(6));
              await history.replaceTheseTracksInHistory(
                (e) => e.id == from && e.dateAddedMS.toDaysSince1970() == day,
                (old) => _Listen(to, old.dateAddedMS),
              );
            case 5:
              history.addTracksToHistoryOnly([randomListen()]);
              expectRowsMatchFreshCount(history, 'added without a refresh, step $step');
              history.historyMap.refresh();
            case 6:
              history.historyMap.value = _copyOfHistory(history.historyMap.value);
          }
          expectRowsMatchFreshCount(history, 'edit $edit, step $step');
        }
      });
    }

    test('switching the grouping refreshes the history, drops the highlight and stops the old rows from listening', () async {
      final history = await _loadedHistory(dir);
      await history.addTracksToHistory([
        ...List.generate(5, (i) => _Listen('a', at(1, i))),
        _Listen('b', at(1, 5)),
        _Listen('a', at(1, 6)),
      ]);
      final day = dayKey(1);
      final dayItems = history.historyMap.value[day]!;
      int refreshes = 0;
      history.historyMap.addListener(() => refreshes++);
      final previousRowsCounts = <int>[];
      final refreshesWhenReplaced = <int>[];
      void onDayRowsReplaced(HistoryDayRows<_Listen> previousRows) {
        previousRowsCounts.add(previousRows.countOf(day, dayItems));
        refreshesWhenReplaced.add(refreshes);
      }

      history.addDayRowsReplacedListener(onDayRowsReplaced);

      history.highlightedItem.value = history.getListenScrollPosition(listenMS: at(1, 2));
      expect(history.highlightedItem.value!.indexOfSmallList, 4);
      history.itemsGrouping.value = HistoryItemsGrouping.successive;
      expect(refreshes, 1);
      expect(previousRowsCounts, [7]);
      expect(refreshesWhenReplaced, [0], reason: 'listeners run before the refresh');
      expect(history.highlightedItem.value, null);
      final groupedRows = history.dayRows;
      expect(groupedRows.countOf(day, dayItems), 3);
      expect(history.getListenScrollPosition(listenMS: at(1, 2)).indexOfSmallList, 2);

      history.removeDayRowsReplacedListener(onDayRowsReplaced);

      history.itemsGrouping.value = HistoryItemsGrouping.sameDay;
      expect(refreshes, 2);
      expect(history.dayRows.countOf(day, dayItems), 2);
      expect(history.getListenScrollPosition(listenMS: at(1, 2)).indexOfSmallList, 0);

      history.itemsGrouping.value = HistoryItemsGrouping.none;
      expect(refreshes, 3);
      expect(history.dayRows.countOf(day, dayItems), 7);

      history.subItemReads = 0;
      history.historyMap.refresh();
      expect(groupedRows.countOf(day, dayItems), 3);
      expect(history.subItemReads, 0, reason: 'the old rows kept their counts');
    });
  });
}
