/// 「关于」弹窗：版本、定位、隐私边界、数据在哪
///
/// 为什么单独做：这几个问题（"会不会联网""我的课表存在哪""要不要权限"）
/// 是用户装完第一件事就想知道的，以前只有一行副标题，点不动。
library;

import 'package:flutter/material.dart';

import '../../core/app_info.dart';

Future<void> showAboutKebiao(BuildContext context, {String? dataDir}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('关于课表'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'v$kAppVersion ($kAppBuild)',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '离线优先、零第三方依赖的 Android 课表。'
                '数据就是几份纯文本文件，可以直接带走。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 14),
              const _Item(
                icon: Icons.wifi_off,
                title: '不联网',
                detail: '发布版 APK 不含网络权限，系统层面就断网；'
                    '课表数据不会离开这台设备。',
              ),
              const _Item(
                icon: Icons.shield_outlined,
                title: '不申请权限',
                detail: '除了系统自带的那条占位权限，没有任何用户可见权限'
                    '（不读存储、不读相册、不读通讯录）。',
              ),
              const _Item(
                icon: Icons.folder_outlined,
                title: '数据在哪',
                detail: '应用私有目录 schools/<学校>/ 下的 base_course.txt / '
                    'course_patch.txt / exam_note.txt / time_config.ini；'
                    '在「我的 → 数据存储位置」能直接看到。',
              ),
              const _Item(
                icon: Icons.extension_outlined,
                title: '插件',
                detail: '导入规则是 JSON 数据，装错删掉即可，不影响已有课表；'
                    '入口在「我的 → 导入规则（插件）」。',
              ),
              if (dataDir != null && dataDir.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: SelectableText(
                    dataDir,
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: Colors.grey,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
      ],
    ),
  );
}

class _Item extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;

  const _Item({required this.icon, required this.title, required this.detail});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: Colors.grey.shade600),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}
