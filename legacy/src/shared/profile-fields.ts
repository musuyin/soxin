import { z } from 'zod'

const label = z.string().trim().min(1).max(120)

export const profileFieldSchema = z.strictObject({
  en: label.regex(/\p{Script=Latin}/u, 'Enter an English label'),
  zh: label.regex(/\p{Script=Han}/u, 'Enter a Chinese label'),
  aliases: z.array(label).max(40).default([]),
})

export type ProfileLabel = {
  id: string
  en: string | null
  zh: string | null
  aliases: string[]
}
export type ProfileLabelKind = 'field' | 'tag'

export function profileAliasKey(value: string) {
  return value.normalize('NFKC').toLowerCase().replace(/[\s_-]+/g, ' ').trim()
}

export function profileFieldLabel(field: ProfileLabel) {
  return field.zh && field.en ? field.zh + ' / ' + field.en : field.aliases[0] ?? field.id
}

const defaults: [id: string, en: string, zh: string, aliases?: string[]][] = [
  ['name', 'Name', '姓名', ['Full name', 'Legal name']],
  ['preferred-name', 'Preferred name', '首选称呼', ['Nickname', '昵称']],
  ['gender', 'Gender', '性别'],
  ['citizenship', 'Citizenship', '公民身份', ['Nationality', '国籍']],
  ['education', 'Education', '教育背景'],
  ['employment-status', 'Employment status', '就业状态', ['Employment']],
  ['current-role', 'Current role', '目前职位'],
  ['current-work', 'Current work', '当前工作'],
  ['work-history', 'Work history', '工作经历', ['Career history', '职业经历']],
  ['internship-history', 'Internship history', '实习经历'],
  ['career-direction', 'Career direction', '职业方向', ['Career focus']],
  ['career-interest', 'Career interest', '职业兴趣'],
  ['career-preference', 'Career preference', '职业偏好'],
  ['work-preference', 'Work preference', '工作偏好'],
  ['work-style', 'Work style', '工作方式'],
  ['project-experience', 'Project experience', '项目经历'],
  ['personal-project', 'Personal project', '个人项目'],
  ['long-term-project', 'Long-term project', '长期项目'],
  ['product-ideas', 'Product ideas', '产品构想'],
  ['development-direction', 'Personal development direction', '个人开发方向'],
  ['technical-skills', 'Technical skills', '技术技能'],
  ['technical-foundation', 'Technical foundation', '技术基础'],
  ['technical-experience', 'Technical experience', '技术经验', ['技术经历']],
  ['cloud-infrastructure-experience', 'Cloud infrastructure experience', '云基础设施经验'],
  ['personal-knowledge', 'Personal knowledge', '个人知识管理'],
  ['communication-preference', 'Communication preference', '交流偏好', ['沟通偏好']],
  ['expression-style', 'Expression style', '表达风格'],
  ['learning-style', 'Learning style', '学习方式'],
  ['interests', 'Interests', '兴趣爱好', ['Hobbies', '兴趣', '爱好']],
  ['reading', 'Reading', '阅读', ['Reading habits', '阅读习惯']],
  ['gaming', 'Gaming', '游戏'],
  ['exercise-habits', 'Exercise habits', '健身习惯'],
  ['shopping-preference', 'Shopping preference', '购物偏好', ['Shopping preferences']],
  ['style-preference', 'Style preference', '风格偏好'],
  ['clothing-preference', 'Clothing preference', '穿衣偏好', ['着装偏好']],
  ['aesthetic-preference', 'Aesthetic preference', '审美偏好'],
  ['time-preference', 'Time preference', '时间偏好'],
  ['lifestyle-preference', 'Lifestyle preference', '生活偏好'],
  ['living-situation', 'Living situation', '当前居住情况'],
  ['living-preference', 'Living preference', '居住偏好'],
  ['housing-goal', 'Housing goal', '住房目标'],
  ['living-aspiration', 'Living aspiration', '居住愿望'],
  ['relationship-preference', 'Relationship preference', '亲密关系偏好'],
  ['family-intentions', 'Marriage and parenthood intentions', '婚育意愿'],
  ['family-choices', 'Marriage and parenthood choices', '婚育选择'],
  ['life-plan', 'Life plan', '人生规划'],
  ['values', 'Personal values', '个人价值观', ['Values', '价值观']],
  ['self-view', 'Self-view', '自我看法'],
  ['action-habits', 'Action habits', '做事习惯'],
  ['decision-habits', 'Major decision habits', '重大决策习惯'],
  ['resource-allocation', 'Resource allocation views', '资源分配观'],
  ['recurring-emotional-experience', 'Recurring emotional experience', '反复出现的情绪体验'],
  ['creative-motivation', 'Creative motivation', '创作动机'],
  ['creative-vision', 'Creative vision', '创作愿景'],
  ['long-term-creative-goal', 'Long-term creative goal', '长期创作目标'],
  ['favorite-tea', 'Favorite tea', '喜欢的茶', ['茶饮偏好']],
]

export const defaultProfileFields: readonly ProfileLabel[] = defaults.map(([id, en, zh, aliases = []]) => ({ id, en, zh, aliases }))

const tagDefaults: typeof defaults = [
  ['general', 'General', '通用'],
  ['identity', 'Identity', '身份', ['个人身份']],
  ['name', 'Name', '姓名'],
  ['work', 'Work', '工作'],
  ['career', 'Career', '职业'],
  ['internship', 'Internship', '实习'],
  ['education', 'Education', '教育'],
  ['undergraduate', 'Undergraduate', '本科'],
  ['technology', 'Technology', '技术'],
  ['programming', 'Programming', '编程'],
  ['tech-stack', 'Tech stack', '技术栈'],
  ['cloud-native', 'Cloud native', '云原生'],
  ['ai-assisted-coding', 'AI-assisted coding', 'AI 辅助编程', ['AI Coding', 'AI辅助编程']],
  ['ai-assisted-learning', 'AI-assisted learning', 'AI 辅助学习', ['AI辅助学习']],
  ['projects', 'Projects', '项目'],
  ['personal-projects', 'Personal projects', '个人项目'],
  ['learn', 'Learning', '学习'],
  ['preferences', 'Preferences', '偏好', ['Preference']],
  ['hobbies', 'Hobbies', '兴趣爱好', ['Interests', '兴趣']],
  ['leisure', 'Leisure', '休闲活动'],
  ['reading', 'Reading', '阅读', ['阅读习惯']],
  ['fiction', 'Fiction', '小说偏好'],
  ['writing', 'Writing', '写作'],
  ['gaming', 'Gaming', '游戏'],
  ['indie-games', 'Indie games', '独立游戏'],
  ['game-development', 'Game development', '游戏创作'],
  ['fitness', 'Fitness', '健身', ['健身经历']],
  ['wellbeing', 'Wellbeing', '身心状态'],
  ['lifestyle', 'Lifestyle', '生活方式'],
  ['life-choices', 'Life choices', '生活选择', ['Life choice']],
  ['housing-goals', 'Housing goals', '住房目标', ['Housing goal']],
  ['private-space', 'Private space', '私人空间'],
  ['dormitory', 'Dormitory', '宿舍'],
  ['relationships', 'Relationships', '人际关系'],
  ['family', 'Family', '家庭'],
  ['values', 'Values', '价值取向'],
  ['long-term-goals', 'Long-term goals', '长期目标'],
  ['self-assessment', 'Self-assessment', '自我评价'],
]

export const defaultProfileTags: readonly ProfileLabel[] = tagDefaults.map(([id, en, zh, aliases = []]) => ({ id, en, zh, aliases }))
