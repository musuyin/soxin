# Open design questions

Write your answer beneath each question. Decisions above **Mobile rebuild** refer to the archived service. The mobile answers supersede them for the Flutter app.

### Implementation language

Should the service use TypeScript and Node.js to reuse the Discord bridge directly, or do you prefer another stack?

Answer: TypeScript is good.

设计要求：

整体采用现代日系极简风格。

以黑、白、灰为主要配色，薄荷绿作为少量强调色。

使用充足的留白、清晰的视觉层级和统一的间距。

使用细腻的边框、柔和的阴影和适度圆角。

优先保证排版、字体与色彩的一致性。

使用 Motion 添加轻微的悬停和过渡动画。

支持深色模式和移动端响应式布局。

避免过度使用渐变、玻璃拟态和复杂动画。

使用共享设计变量，避免每个组件分别定义样式。

保持组件可复用，并符合基本的无障碍要求。

### Memory model

Which provider and invocation method should the first memory adapter support for retrieval, text extraction, and meal photos?

Answer: Codex CLI in local. High level model uses GPT6.2 Sol High. Low level model uses GPT6 Luna High

### Session controls

Should Discord allow users to change the configured model?

Answer: I think this function is not fit to our goal so we should remove it. Also remove it from our documents.

### Meal date

If you report yesterday's dinner today, should Diet store the meal date separately from the creation timestamp?

Answer: Yes, the creation timestamp don't need to be the same as date.

### Finance records

Should income and expenses use separate tables? Should each monthly total be per currency, with integer amounts in minor units (for example, 1250 for CNY 12.50)? Should details be plain text or structured line items?

Answer: I think it is best to use separate tables. But we can show them in the same window and two different blocks in the dashboard. The amounts should be shown as 12.50. Details can be stored as json but when they are shown, we can create a table for a better view.

### Memory lifecycle

What should installing and uninstalling memory do from the user's perspective? For example, should a domain be removable from retrieval while its records remain on disk?

Answer: No, all the memory should keep in the database. The installing is means loading the retrieved memory into user's input. And the uninstalling is don't load those memory into input (Sounds like do nothing).

### Android memory

Which existing memory collections, if any, should be imported into the Android installation?

Answer: Select the collections explicitly on first connection after previewing the records. The initial selection for the owner's phone is still open.

Initial collections:

### Android app distribution

For the first Android app, is a SoXin APK with a one-time Termux installation and approval acceptable, or is a self-contained APK required?

Answer: Use a SoXin APK with Termux as the runtime and reuse the existing Dashboard.

### Git memory format

Can SoXin keep SQLite as its device-local working store and publish a lossless CSV representation to the memory repository, or should the service operate directly on CSV?

Answer: Implement lossless CSV round trips first, then use CSV for live memory reads and writes. Include profile history and the field and tag directories.

### Git synchronization

Should the first version sync manually and when SoXin opens, or should it also attempt a daily background sync while the app is closed?

Answer: Provide manual sync, a daily background attempt and catch-up when the app opens.

### Chat adapter selection and distribution

How should the App and Discord chat adapters be started and distributed?

Answer: Run one input/output adapter at a time. Publish the Android App as the release artifact. Keep Discord available from a source checkout through an explicit `npm run discord` command.

### Offline chat

Should messages sent offline automatically run in order when connectivity returns, as proposed, or should the owner explicitly send saved drafts?

The preview keeps failed messages for manual retry. Automatic resumption remains open.

Answer:

### Mobile rebuild

Which platforms and model providers should the rebuilt product support?

Answer: Keep Android and iOS, retire the desktop and Discord editions, and replace Codex CLI with configurable APIs. Implement DeepSeek first and let the owner enter their own API credentials and switch models. Implement iOS in source before device tooling is available.

How should the app organize chat, health, and finance?

Answer: Keep chat, make Health the default screen, and put categorized monthly statements on a separate Finance screen. Make both domains available to the model through the app. Retire Termux and the persistent SoXin service. Consider same-device SoAccount integration later.

Should selected model-generated writes be eligible for automatic saving after the initial release? The proposed default is a preview and confirmation.

Answer:

How should the mobile app store and transfer memory?

Answer: Store memory on the phone in SQLite. Retire Git synchronization. Use CSV import and export for explicit transfer and backup, and allow model assistance through the configured API. A local copy of a legacy CSV snapshot can be used for one-time migration.

### Chat projects and Data

How should navigation and finance entry work in v0.2.0?

Answer: Keep Chat and Data as the two tabs. Chat includes General, Health, and Finance projects. Health summarizes today and Finance charts six months of income and expenses. Keep finance statements readable in Data and process finance changes through AI.

### Conversation refresh

Answer: Set refresh separately for General, Health, and Finance. Offer never, daily, weekly, and monthly. Default to never for General, daily for Health, and monthly for Finance.

### Long iOS background replies

Should long-running iOS replies be handed off to a service that can continue processing after the operating system suspends local execution?

Answer:
