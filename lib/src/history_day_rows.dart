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

class _GroupedDayRows<T extends ItemWithDate, E> extends HistoryDayRows<T> {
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

  @override
  int countOf(int day, List<T> dayItems) => _groupedDayOf(day, dayItems).rowsCount;

  @override
  int itemIndexOf(int day, List<T> dayItems, int rowIndex) {
    final rowStarts = _rowStartsOf(day, dayItems);
    return rowStarts[rowIndex];
  }

  @override
  int rowIndexOf(int day, List<T> dayItems, int itemIndex) {
    final rowStarts = _rowStartsOf(day, dayItems);
    int low = 0;
    int high = rowStarts.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (rowStarts[mid] <= itemIndex) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  @override
  int itemsCountOf(int day, List<T> dayItems, int rowIndex) {
    final rowStarts = _rowStartsOf(day, dayItems);
    final nextRowIndex = rowIndex + 1;
    final rowEnd = nextRowIndex < rowStarts.length ? rowStarts[nextRowIndex] : dayItems.length;
    return rowEnd - rowStarts[rowIndex];
  }

  _GroupedDay<T> _groupedDayOf(int day, List<T> dayItems) {
    final cached = _groupedDays[day];
    if (cached != null && identical(cached.items, dayItems) && cached.itemsCount == dayItems.length) return cached;
    final rowsCount = _countRows(dayItems);
    return _groupedDays[day] = _GroupedDay(dayItems, dayItems.length, rowsCount);
  }

  Int32List _rowStartsOf(int day, List<T> dayItems) {
    final groupedDay = _groupedDayOf(day, dayItems);
    return groupedDay.rowStarts ??= _computeRowStarts(dayItems, groupedDay.rowsCount);
  }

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

  Int32List _computeRowStarts(List<T> dayItems, int rowsCount) {
    final rowStarts = Int32List(rowsCount);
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

class _GroupedDay<T> {
  final List<T> items;
  final int itemsCount;
  final int rowsCount;
  Int32List? rowStarts;

  _GroupedDay(this.items, this.itemsCount, this.rowsCount);
}
