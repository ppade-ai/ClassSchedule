/// 场景化提示词：把"让 AI 输出什么"变成可复制的短提示
///
/// 为什么不直接把 ai_skill.md 全文塞进去：用户手机上复制 300 行太长，
/// 也没必要——每个场景只要它需要的那部分字段表。
library;

/// 场景
enum AiScene {
  /// 实验课 / 集中周这种"不在固定格子里的课"
  labCourse,

  /// 整张课表（学校里正常上的课）
  wholeTable,

  /// 调课（某一周的某一节换掉）
  adjust,
}

extension AiSceneText on AiScene {
  String get label => switch (this) {
        AiScene.labCourse => '实验课 / 集中周',
        AiScene.wholeTable => '整张课表',
        AiScene.adjust => '调课（某周某节）',
      };

  /// 这个场景要 AI 产出什么
  String get want => switch (this) {
        AiScene.labCourse => 'CSV（通用表格）',
        AiScene.wholeTable => 'CSV（通用表格）',
        AiScene.adjust => 'CSV（补丁表格）',
      };
}

const String _rulesCommon = '''
【输出格式硬要求】
1. 只输出内容本身，不要解释；用三个反引号围栏包住
2. 字段里出现英文逗号就用双引号包住整个字段
3. 不确定的字段留空，不要编造
4. 星期用 1~7 的数字；节次、周次用数字；"1-2节"这种要拆成起始/结束两列
''';

/// 生成提示词
String buildAiPrompt(AiScene scene, {String? extra}) {
  final buf = StringBuffer();
  buf.writeln('你是课表数据整理助手。把下面的课表内容整理成 CSV，供「课表 App」导入。');
  buf.writeln();
  switch (scene) {
    case AiScene.labCourse:
      buf.writeln('【任务】把其中的实验课 / 集中周课程整理成可导入的行。');
      buf.writeln('实验课一般没有固定格子，请尽量从文字里推断：星期、起始节、结束节、'
          '起始周、结束周；推不出来的留空。');
      buf.writeln();
      buf.writeln('表头（12 列，顺序可任意）：');
      buf.writeln('课程名称,类型,教师,教室,星期,起始节,结束节,起始周,结束周,周类型,颜色,备注');
      buf.writeln('· 类型：☆讲课 / ★实验 / ○上机 / ●实践（实验课一律 ★）');
      buf.writeln('· 周类型：留空=每周，单=仅奇数周，双=仅偶数周');
      buf.writeln('· 颜色一律留空');
    case AiScene.wholeTable:
      buf.writeln('【任务】把整张课表整理成下面的表头（12 列，顺序可任意）：');
      buf.writeln('课程名称,类型,教师,教室,星期,起始节,结束节,起始周,结束周,周类型,颜色,备注');
      buf.writeln('一行 = 一条「星期 × 节次」。同一门课周一和周三都上就输出两行；');
      buf.writeln('周次断档（如 1-8 与 10-16）拆成两行；单双周用「周类型」列表达，不要拆行。');
    case AiScene.adjust:
      buf.writeln('【任务】按我的调课要求，输出补丁表格（15 列）：');
      buf.writeln('定位类型|定位值|星期|起始节|结束节|周类型|操作|课程名称|类型|教师|教室|颜色|过期日期|备注');
      buf.writeln('· 定位类型：weekOffset（第几周）/ exactDate（具体日期 YYYY-MM-DD）/ everyWeek');
      buf.writeln('· 操作：replace 替换 / add 加课 / cancel 停课');
      buf.writeln('· 只想"这一周换教室"就输出 replace，并把新教室写进「教室」列');
      buf.writeln('· 补丁不要动基础课表，只写这一处的变化');
  }
  buf.writeln();
  buf.writeln(_rulesCommon);
  if (extra != null && extra.trim().isNotEmpty) {
    buf.writeln();
    buf.writeln('【补充要求】');
    buf.writeln(extra.trim());
  }
  buf.writeln();
  buf.writeln('下面是课表内容（可能是图片，也可能是文字）：');
  return buf.toString();
}

/// 结果异常时的追问提示（让用户能直接贴给 AI 再问一次）
String buildRetryPrompt(AiScene scene, String problem) {
  final buf = StringBuffer();
  buf.writeln('你上一条回复我没法解析，问题：$problem');
  buf.writeln('请**只**重新输出 ${scene.want}，不要任何解释文字。');
  buf.writeln('表头必须是：');
  buf.writeln(scene == AiScene.adjust
      ? '定位类型|定位值|星期|起始节|结束节|周类型|操作|课程名称|类型|教师|教室|颜色|过期日期|备注'
      : '课程名称,类型,教师,教室,星期,起始节,结束节,起始周,结束周,周类型,颜色,备注');
  return buf.toString();
}
