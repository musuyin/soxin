enum ChatProject {
  general('General', '处理日常问题和个人事务。'),
  health('Health', '帮助用户整理健康日记、查看记录和理解变化。'),
  finance('Finance', '帮助用户整理收支和查看账目。有明确的入账或修改要求时，提示用户核对待确认记录。');

  const ChatProject(this.label, this.instructions);

  final String label;
  final String instructions;

  static ChatProject? parse(Object? value) =>
      values.where((project) => project.name == value).firstOrNull;

  bool supports(Object? kind) => switch (this) {
    ChatProject.general => true,
    ChatProject.health => const {
      'meal',
      'water',
      'sleep',
      'body',
      'period',
      'workout',
    }.contains(kind),
    ChatProject.finance => kind == 'finance',
  };
}

enum SessionRefresh {
  never('不刷新'),
  daily('每天'),
  weekly('每周'),
  monthly('每月');

  const SessionRefresh(this.label);
  final String label;

  static String key(ChatProject project) => 'chat_refresh_${project.name}';

  static SessionRefresh setting(
    ChatProject project,
    Map<String, String> prefs,
  ) =>
      values.where((item) => item.name == prefs[key(project)]).firstOrNull ??
      switch (project) {
        ChatProject.general => never,
        ChatProject.health => daily,
        ChatProject.finance => monthly,
      };

  DateTime? periodStart(DateTime time) => switch (this) {
    never => null,
    daily => DateTime(time.year, time.month, time.day),
    weekly => DateTime(time.year, time.month, time.day - time.weekday + 1),
    monthly => DateTime(time.year, time.month),
  };
}
