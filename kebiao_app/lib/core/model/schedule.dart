/// 课表网格的**形状**（内核唯一出处）
///
/// 为什么要单独写成常量：这个数字以前在 UI 里散落成 4 处字面量 `10`
/// （`grid_metrics` 两处、`dynamic_grid` 一处、`timetable_page` 一处），
/// 而解析层完全不知道有上界——于是一行「结束节=15」的数据能落盘，
/// 渲染时 `H[14]` 直接 RangeError，课表整周红屏且重启不恢复。
///
/// 现在的约定：**写入与解析都按这里的上界校验**，越界数据进不了模型；
/// 渲染层另外做一次 clamp 兜底，任何残余异常都不可能把课表打崩。
library;

/// 一天几节课 = 课表网格的行数
///
/// 12 节课的学校暂不支持（见路线图阶段 6）；在支持之前，
/// 越界的数据必须被明确拒绝，而不是悄悄写进去把网格打崩。
const int kPeriodCount = 10;

/// 星期范围（1 = 周一）
const int kMinWeekday = 1;
const int kMaxWeekday = 7;

/// 节次是否在可渲染范围内
bool isRenderablePeriod(int p) => p >= 1 && p <= kPeriodCount;

/// 星期是否在可渲染范围内
bool isRenderableWeekday(int w) => w >= kMinWeekday && w <= kMaxWeekday;
