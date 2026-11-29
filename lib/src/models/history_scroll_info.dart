/// ```dart
/// (itemsToScroll * Dimensions.itemHeight) + (daysToScroll * headerHeight)
/// ```
/// items here are the shown rows, see [HistoryDayRows].
class HistoryScrollInfo {
  final int indexOfSmallList;
  final int dayToHighLight;
  final int itemsToScroll;
  final int daysToScroll;

  HistoryScrollInfo({
    required this.indexOfSmallList,
    required this.dayToHighLight,
    required this.itemsToScroll,
    required this.daysToScroll,
  });

  double toScrollOffset(double itemHeight, double headerHeight) {
    return (itemsToScroll * itemHeight) + (daysToScroll * headerHeight);
  }
}
