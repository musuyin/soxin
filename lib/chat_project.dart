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
    }.contains(kind),
    ChatProject.finance => kind == 'finance',
  };
}
