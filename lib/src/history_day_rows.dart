// by claude
part of 'history_manager_mixin.dart';

/// how the items of a day are shown in the history page, one row per item by default.
class HistoryDayRows<T> {
  int countOf(int day, List<T> dayItems) => dayItems.length;

  int itemIndexOf(int day, List<T> dayItems, int rowIndex) => rowIndex;

  int rowIndexOf(int day, List<T> dayItems, int itemIndex) => itemIndex;

  int itemsCountOf(int day, List<T> dayItems, int rowIndex) => 1;

  /// any other refresh of [historyMap] can come from changes to already listed items.
  void _refreshAfterAddingItems(RxBase<Object?> historyMap) => historyMap.refresh();

  void _dispose() {}
}

abstract class _GroupedDayRows<T extends ItemWithDate, E> extends HistoryDayRows<T> {
  final HistoryManager<T, E> _historyManager;

  _GroupedDayRows(this._historyManager) {
    _historyManager.historyMap.addListener(_onHistoryRefreshed);
  }

  final _groupedDays = <int, _GroupedDay<T>>{};
  bool _isAddingItems = false;

  @override
  void _dispose() => _historyManager.historyMap.removeListener(_onHistoryRefreshed);

  @override
  void _refreshAfterAddingItems(RxBase<Object?> historyMap) {
    _isAddingItems = true;
    historyMap.refresh();
    _isAddingItems = false;
  }

  void _onHistoryRefreshed() {
    if (_isAddingItems) return; // -- the new length is enough to recount these days
    _groupedDays.clear();
  }

  int _countRows(List<T> dayItems);

  Int32List _computeRowItems(_GroupedDay<T> groupedDay, List<T> dayItems);

  int _rowItemIndexOf(List<T> dayItems, int itemIndex) => itemIndex;

  @override
  int countOf(int day, List<T> dayItems) => _groupedDayOf(day, dayItems).rowsCount;

  @override
  int itemIndexOf(int day, List<T> dayItems, int rowIndex) {
    final rowItems = _rowItemsOf(day, dayItems);
    return rowItems[rowIndex];
  }

  @override
  int rowIndexOf(int day, List<T> dayItems, int itemIndex) {
    final rowItems = _rowItemsOf(day, dayItems);
    final rowItemIndex = _rowItemIndexOf(dayItems, itemIndex);
    int low = 0;
    int high = rowItems.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (rowItems[mid] <= rowItemIndex) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  _GroupedDay<T> _groupedDayOf(int day, List<T> dayItems) {
    final cached = _groupedDays[day];
    if (cached != null && identical(cached.items, dayItems) && cached.itemsCount == dayItems.length) return cached;
    final rowsCount = _countRows(dayItems);
    return _groupedDays[day] = _GroupedDay(dayItems, dayItems.length, rowsCount);
  }

  Int32List _rowItemsOf(int day, List<T> dayItems) {
    final groupedDay = _groupedDayOf(day, dayItems);
    return groupedDay.rowItems ??= _computeRowItems(groupedDay, dayItems);
  }
}

class _SuccessiveDayRows<T extends ItemWithDate, E> extends _GroupedDayRows<T, E> {
  _SuccessiveDayRows(super._historyManager);

  @override
  int itemsCountOf(int day, List<T> dayItems, int rowIndex) {
    final rowStarts = _rowItemsOf(day, dayItems);
    final nextRowIndex = rowIndex + 1;
    final rowEnd = nextRowIndex < rowStarts.length ? rowStarts[nextRowIndex] : dayItems.length;
    return rowEnd - rowStarts[rowIndex];
  }

  @override
  int _countRows(List<T> dayItems) {
    int rowsCount = 0;
    E? previous;
    for (final item in dayItems) {
      final subItem = _historyManager.mainItemToSubItem(item);
      if (subItem != previous) rowsCount++;
      previous = subItem;
    }
    return rowsCount;
  }

  @override
  Int32List _computeRowItems(_GroupedDay<T> groupedDay, List<T> dayItems) {
    final rowStarts = Int32List(groupedDay.rowsCount);
    int rowIndex = 0;
    E? previous;
    for (int i = 0; i < dayItems.length; i++) {
      final subItem = _historyManager.mainItemToSubItem(dayItems[i]);
      if (subItem != previous) rowStarts[rowIndex++] = i;
      previous = subItem;
    }
    return rowStarts;
  }
}

class _SameDayRows<T extends ItemWithDate, E> extends _GroupedDayRows<T, E> {
  _SameDayRows(super._historyManager);

  @override
  int itemsCountOf(int day, List<T> dayItems, int rowIndex) {
    final groupedDay = _groupedDayOf(day, dayItems);
    groupedDay.rowItems ??= _computeRowItems(groupedDay, dayItems);
    return groupedDay.rowItemsCounts[rowIndex];
  }

  @override
  int _rowItemIndexOf(List<T> dayItems, int itemIndex) {
    if (itemIndex <= 0) return itemIndex;
    final subItem = _historyManager.mainItemToSubItem(dayItems[itemIndex]);
    for (int i = 0; i < itemIndex; i++) {
      if (_historyManager.mainItemToSubItem(dayItems[i]) == subItem) return i;
    }
    return itemIndex;
  }

  @override
  int _countRows(List<T> dayItems) {
    final subItems = <E>{};
    for (final item in dayItems) {
      subItems.add(_historyManager.mainItemToSubItem(item));
    }
    return subItems.length;
  }

  @override
  Int32List _computeRowItems(_GroupedDay<T> groupedDay, List<T> dayItems) {
    final rowsCount = groupedDay.rowsCount;
    final rowItems = Int32List(rowsCount);
    final rowItemsCounts = Int32List(rowsCount);
    final rowOfSubItem = <E, int>{};
    for (int i = 0; i < dayItems.length; i++) {
      final subItem = _historyManager.mainItemToSubItem(dayItems[i]);
      final existingRow = rowOfSubItem[subItem];
      if (existingRow != null) {
        rowItemsCounts[existingRow]++;
        continue;
      }
      final rowIndex = rowOfSubItem.length;
      rowOfSubItem[subItem] = rowIndex;
      rowItems[rowIndex] = i;
      rowItemsCounts[rowIndex] = 1;
    }
    groupedDay.rowItemsCounts = rowItemsCounts;
    return rowItems;
  }
}

class _GroupedDay<T> {
  final List<T> items;
  final int itemsCount;
  final int rowsCount;
  Int32List? rowItems;

  /// same day rows only, set along with [rowItems].
  late Int32List rowItemsCounts;

  _GroupedDay(this.items, this.itemsCount, this.rowsCount);
}

typedef HistoryDayRowsReplacedListener<T> = void Function(HistoryDayRows<T> previousRows);
