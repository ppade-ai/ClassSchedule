/// 内置规则集：把历史上的「通用表格（CSV）→ 标准行」逻辑**完整表达成 JSON 数据**。
///
/// 这条规则集本身就是插件写法的参考实现：
/// - 表头别名按优先级排列（列顺序任意、列名叫法可不同）
/// - 值归一交给 map（`周一`→`1`、`每周`→空），未命中原样放行、由内核用标准文案报错
/// - 正则只做「校验」或「取数字」这类浅层变换，深判断一律留给内核
/// - 目标格式的必填字段在加载期就会核对，所以规则永远不会漏列
library;

import 'rule_parse.dart';
import 'rule_spec.dart';

/// 规则集 JSON（schema v1）。改这里等于改「通用表格导入」的行为。
const String kBuiltinRuleJson = r'''
{
  "schema": 1,
  "id": "kebiao.builtin",
  "title": "内置通用表格规则",
  "noMatch": "表头无法识别：请使用模板列名（基础课需含「课程名称/星期/起始节」；调课需含「定位类型/操作」）",
  "split": { "header": true, "comment": "#", "delimiter": "auto" },
  "rules": [
    {
      "id": "patch.v1",
      "title": "调课 / 临时课",
      "target": "patch",
      "detect": { "anyOf": [["locationType"], ["action"]] },
      "fields": [
        { "name": "locationType", "label": "定位类型",
          "from": ["定位类型", "定位方式"], "required": true },
        { "name": "locationValue", "label": "定位值",
          "from": ["定位值", "日期", "公历日期", "周序号"], "required": true },
        { "name": "weekday", "label": "星期", "from": ["星期", "周几"], "required": true,
          "ops": [ { "op": "map", "values": {
            "周一": "1", "周二": "2", "周三": "3", "周四": "4", "周五": "5",
            "周六": "6", "周日": "7", "周天": "7" } } ] },
        { "name": "startPeriod", "label": "起始节",
          "from": ["起始节", "开始节", "起始节次"], "required": true,
          "ops": [ { "op": "regex", "extract": true, "pattern": "\\d+", "group": 0 } ] },
        { "name": "endPeriod", "label": "结束节",
          "from": ["结束节", "结束节次"], "required": true,
          "ops": [ { "op": "regex", "extract": true, "pattern": "\\d+", "group": 0 } ] },
        { "name": "weekType", "label": "周类型", "from": ["周类型", "单双周"],
          "ops": [ { "op": "map", "values": {
            "每周": "", "单周": "单", "双周": "双", "单": "单", "双": "双",
            "单数周": "单", "双数周": "双" } } ] },
        { "name": "action", "label": "操作", "from": ["操作", "操作类型"], "required": true,
          "ops": [ { "op": "map", "ignoreCase": true, "values": {
            "加课": "add", "新增": "add", "覆盖": "replace", "替换": "replace",
            "停课": "remove", "清空": "remove", "改教师教室": "modify" } } ] },
        { "name": "name", "label": "课程名称", "from": ["课程名称", "课程名", "课程", "名称"] },
        { "name": "type", "label": "类型", "from": ["类型", "课程类型"],
          "ops": [ { "op": "map", "values": {
            "讲课": "☆", "理论": "☆", "实验": "★", "上机": "○", "实践": "●" } } ] },
        { "name": "teacher", "label": "教师", "from": ["教师", "任课教师", "上课教师", "老师"] },
        { "name": "room", "label": "教室", "from": ["教室", "上课地点", "地点", "校区教室"] },
        { "name": "color", "label": "颜色", "from": ["颜色", "课表颜色"],
          "ops": [ { "op": "regex", "pattern": "^#[0-9a-fA-F]{6}$", "example": "#RRGGBB" } ] },
        { "name": "expireDate", "label": "过期日期", "from": ["过期日期", "失效日期"] },
        { "name": "remark", "label": "备注", "from": ["备注", "说明"] }
      ]
    },
    {
      "id": "base.v1",
      "title": "基础课表",
      "target": "base",
      "detect": { "anyOf": [["name", "weekday", "startPeriod"]] },
      "fields": [
        { "name": "name", "label": "课程名称",
          "from": ["课程名称", "课程名", "课程", "名称"], "required": true },
        { "name": "type", "label": "类型", "from": ["类型", "课程类型"], "required": true,
          "ops": [ { "op": "map", "values": {
            "讲课": "☆", "理论": "☆", "实验": "★", "上机": "○", "实践": "●" } } ] },
        { "name": "teacher", "label": "教师", "from": ["教师", "任课教师", "上课教师", "老师"] },
        { "name": "room", "label": "教室", "from": ["教室", "上课地点", "地点", "校区教室"] },
        { "name": "weekday", "label": "星期", "from": ["星期", "周几", "上课星期"], "required": true,
          "ops": [ { "op": "map", "values": {
            "周一": "1", "周二": "2", "周三": "3", "周四": "4", "周五": "5",
            "周六": "6", "周日": "7", "周天": "7", "星期天": "7" } } ] },
        { "name": "startPeriod", "label": "起始节",
          "from": ["起始节", "开始节", "起始节次"], "required": true,
          "ops": [ { "op": "regex", "extract": true, "pattern": "\\d+", "group": 0 } ] },
        { "name": "endPeriod", "label": "结束节",
          "from": ["结束节", "结束节次"], "required": true,
          "ops": [ { "op": "regex", "extract": true, "pattern": "\\d+", "group": 0 } ] },
        { "name": "startWeek", "label": "起始周",
          "from": ["起始周", "开始周", "起始周次"], "required": true },
        { "name": "endWeek", "label": "结束周",
          "from": ["结束周", "结束周次"], "required": true },
        { "name": "weekType", "label": "周类型", "from": ["周类型", "单双周"],
          "ops": [ { "op": "map", "values": {
            "每周": "", "单周": "单", "双周": "双", "单": "单", "双": "双",
            "单数周": "单", "双数周": "双" } } ] },
        { "name": "color", "label": "颜色", "from": ["颜色", "课表颜色"],
          "ops": [ { "op": "regex", "pattern": "^#[0-9a-fA-F]{6}$", "example": "#RRGGBB" } ] },
        { "name": "remark", "label": "备注", "from": ["备注", "说明"] }
      ]
    }
  ]
}
''';

/// 内置规则集（懒加载一次；JSON 写错是代码 bug，由测试兜住）
RuleSet builtinRuleSet() {
  final cached = _cached;
  if (cached != null) return cached;
  final r = RuleParser.parseSet(kBuiltinRuleJson);
  if (!r.ok || r.value == null) {
    throw StateError('内置规则集不合法：${r.errors.join('\n')}');
  }
  return _cached = r.value!;
}

RuleSet? _cached;
