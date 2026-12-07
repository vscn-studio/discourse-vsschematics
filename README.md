# 复古物语建筑蓝图库

**简体中文** | [English](README.en.md)

在 Discourse 论坛打开 `/schematics`，浏览玩家分享的复古物语建筑蓝图。点开预览卡片，拖动旋转带纹理的 3D 模型，放大查看建筑细节。你还可以查看建筑尺寸、方块数、材料种类、游戏版本和模组依赖，并下载完整的 BuildWright 蓝图。

[项目仓库](https://github.com/vscn-studio/discourse-vsschematics) · [问题反馈](https://github.com/vscn-studio/discourse-vsschematics/issues) · [BuildWright 模组页](https://mods.vintagestory.at/buildwright)

## 浏览与收藏

- 从论坛侧边栏进入「建筑蓝图库」，按建筑名称或蓝图作者搜索。能访问论坛的访客可以查看详情、复制分享链接和下载 `.vsbp`。
- 登录后，点击卡片或详情页上的书签即可收藏，再点一次取消收藏。在「我的收藏」中也可以搜索。
- 详情页分别显示蓝图作者和分享者的论坛账号。分享者可点击 **编辑蓝图详情** 修改自己的蓝图，也可删除蓝图。版主和管理员可编辑或删除所有蓝图。删除时会一并移除关联文件和收藏记录。

## AI建筑

1. 在「我的收藏」右边打开 **AI建筑**（`/schematics/ai`），登录后选择目标游戏版本。插件随附 1.22.0 至 1.22.7 正式版和 1.23.0-pre.1 至 pre.3 的原版注册表快照。模型可检索对应版本的方块和物品 ID、中英文名称、朝向、材质类别、行为及堆叠上限。
2. 选择社区模型，或填写论坛服务器可以访问的公网 HTTPS OpenAI 兼容接口、模型 ID 和服务所需的密钥。接口可填到 `/v1` 或完整的 `/chat/completions` 地址。论坛服务器向该服务发送建筑描述、对话和所需的注册表数据。自定义密钥仅用于当前页面发起的请求。
3. 例如输入「做一座 7 × 9 的橡木小屋，南面开门」，再输入「把窗台换成凿刻花岗岩，箱子里放三根木棍」。每位用户首次使用 AI建筑时默认获得 3 积分，一次性发放，余额长期有效。每次生成或修改预留 1 分，成功保存后消耗，失败或超时返还。社区模型和自定义模型共用余额。在「积分兑换码」中输入管理员发放的码，点击 **兑换积分** 即可补充。
   生成由论坛的 Sidekiq 在后台处理。可以离开页面，稍后再打开「AI建筑」查看进度或下载结果。有效期内的任务会用原请求恢复，重复提交同一请求只计一次。
   「建筑细节」可选简洁、标准或精细。页面会显示等待模型、接收蓝图、查表后继续设计或自动纠错等状态。修改现有建筑时，模型可以只提交新增或覆盖的方块操作。校验通过后保存完整草稿。
4. 点击 **选择本机游戏目录**，选中安装目录或其中的 `assets` 文件夹。浏览器在本机读取形状和 PNG 材质。支持目录授权的浏览器可重新连接上次的目录。使用文件夹选择模式时，重新打开页面后需再次选择。缺少纹理时用材料颜色预览，动态模型可能使用方块选取框近似显示。
5. 旋转预览确认后点击 **下载 .vsbp**，在 BuildWright 中打开。文件保留分层流体、附着面装饰、普通木箱内的物品和 16³ 凿刻数据。草稿和下载仅对作者开放。需要发布到蓝图库时，在游戏中按下节步骤导出轻量 3D 预览。
   蓝图保存后即可下载。预览数据单独加载，加载失败时可点击「重新加载预览」。浏览器无法绘制 3D 时会显示俯视图，颜色越浅表示方块越高。

## 从游戏分享蓝图

1. 在游戏中使用具备轻量 3D 预览导出功能的 BuildWright。打开蓝图库、工作台或编辑器的「保存 / 导出」窗口，点击 **导出文件（轻量 3D 预览）**。
2. 登录论坛，在「建筑蓝图库」点击 **分享蓝图**，选中 `VintagestoryData/Buildwright/Exports/<蓝图名>/` 整个文件夹。使用文件多选时，一次选中该文件夹内的全部文件。
3. 窗口会从导出文件预填蓝图名称、作者和建筑简介。确认或修改后点击 **分享蓝图**。校验通过后会打开详情页，点击 **复制链接** 即可分享，点击 **下载 .vsbp** 可取回原始蓝图。

| 导出文件        | 用途                                                                   |
| --------------- | ---------------------------------------------------------------------- |
| `<蓝图名>.vsbp` | 完整蓝图存档。论坛按原样提供下载，保留分组、方块实体和凿刻数据。       |
| `preview.json`  | 导出清单，记录建筑信息、游戏版本、模组依赖、图集列表和网格的 SHA-256。 |
| `preview.mesh`  | BWPM v1 三维网格，浏览器据此绘制卡片和详情预览。                       |
| `atlas-*.png`   | 网格使用的纹理图集。重复区域共用一份，透明度随 PNG 保留。              |

如果提示缺少图集或网格校验值不符，请重新选择同一次导出的完整文件夹。论坛会在整套文件通过校验后发布蓝图。

## 安装

论坛需要 Discourse `2026.5.0` 或更新版本，查看 3D 预览需要支持 WebGL 的浏览器。插件随附 Three.js，由论坛提供预览所需的脚本和纹理。[Three.js 的 MIT 许可证](public/vendor/LICENSE)

### Docker 部署

在部署目录的 `containers/app.yml` 中，将克隆命令合并到现有的 `hooks.after_code` 列表。

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/vscn-studio/discourse-vsschematics.git
```

在部署目录重建容器以安装插件并执行数据库迁移。以下命令使用标准路径和容器名，后续更新同样通过重建完成。

```sh
cd /var/discourse
./launcher rebuild app
```

### 本地开发

在 Discourse 源码根目录执行以下命令。已有本地源码时，可直接将插件目录放在 `plugins/discourse-vsschematics`，从迁移步骤开始。迁移后重启 Rails、Sidekiq 和前端开发服务，访问 `/schematics`。

```sh
git clone https://github.com/vscn-studio/discourse-vsschematics.git plugins/discourse-vsschematics
RAILS_ENV=development LOAD_PLUGINS=1 bundle exec rake db:migrate
```

## 站点设置与备份

在管理后台的插件列表中打开 **复古物语建筑蓝图库**。进入 **积分兑换码**（`/admin/plugins/discourse-vsschematics/credit-codes`），每行填写一个码，设置本批每码积分（默认 1 分），然后点击 **添加兑换码**。码区分大小写，全站仅可使用一次。重复录入会跳过并保留原面值及使用状态。页面下方的使用记录按兑换时间倒序列出兑换码、用户、入账积分和使用时间。

插件设置中的 `vsschematics_ai_initial_credits` 控制新积分账户的一次性初始积分。升级前已提交的任务沿用旧规则，历史蓝图无需补扣。更新时执行数据库迁移并重启 Rails 和 Sidekiq。`vsschematics_enabled` 默认开启，控制侧边栏入口、蓝图库、AI建筑和文件接口。启用 Discourse AI 并配置默认文本模型后，AI建筑即可使用社区模型。也可在 `vsschematics_ai_model_id` 填写已有模型的数字 ID。值为 0 时跟随 Discourse AI 的默认模型。自定义接口可独立使用。

| AI建筑设置 | 默认值 | 作用 |
| --- | --- | --- |
| `vsschematics_ai_request_timeout_seconds` | 360 秒 | 单次模型调用的总时限，可设 15 至 900 秒。上游网关仍有自己的时限。 |
| `vsschematics_ai_streaming` | 开启 | 逐段接收响应。自定义接口明确拒绝流式请求时，插件会在同一次调用时限内改用普通 JSON。 |
| `vsschematics_ai_max_output_tokens` | 4096 | 单次输出预算，可设 512 至 16384。社区模型还会使用该模型自身的上限。 |
| `vsschematics_ai_lookup_rounds` | 1 | 追加查表轮数，可设 0 至 2。设为 0 时使用首轮材料表。 |
| `vsschematics_ai_repair_attempts` | 1 | 每次生成允许自动重试的次数，可设 0 至 2。模型可以从最后一个完整的放置操作续写，也可以根据校验结果修正蓝图。 |
| `vsschematics_ai_default_detail` | `balanced` | 新蓝图的默认细节，可选 `simple`（简洁）、`balanced`（标准）或 `detailed`（精细）。 |

插件会自动整理材料编号的大小写、缺失的 `game:` 前缀和写反的长方体端点。模型纠错时会收到所选游戏版本中的候选材料。如果最终校验失败，AI建筑页面会保留描述并显示具体原因。

查表和纠错可能增加模型调用次数和服务商费用。同一份成功保存的蓝图只消耗 1 积分。

如果上传返回 HTTP 413，请检查反向代理的请求体大小限制。它需要容纳整份导出以及 multipart 表单开销。蓝图、网格、图集、元数据和收藏均保存在论坛的 PostgreSQL 数据库中，随数据库备份一起恢复。

AI 建筑使用专用的 Sidekiq 队列 `vsschematics_ai`。每个监听 `default` 的 Sidekiq 进程默认为它增加一个独立线程，论坛普通任务积压时仍可领取建筑任务。要同时处理更多建筑，可在 Sidekiq 的进程环境中设置 `VSSCHEMATICS_AI_CONCURRENCY` 后重启。每个并发生成需要一个数据库连接。设为 `0` 可关闭该进程自动添加的线程。已有显式监听 `vsschematics_ai` 的进程沿用其队列配置。

升级时更新 Web 和 Sidekiq，重启后可在 `/sidekiq` 的工作进程列表确认 `vsschematics_ai` 已有人监听。首次升级会从旧队列接续仍有效的生成请求，包括使用自定义模型的请求。页面显示自提交起的时间，并分别提示排队、工作进程离线、队列暂停和等待模型响应。超过 30 分钟仍未领取的请求会释放预留积分，可用页面保留的描述再次提交。

## 开发测试

要从干净的原版安装重新生成某个补丁的元数据，在插件目录运行 `./script/catalog/export.ps1 -GameDir '游戏安装目录'`。此开发工具使用 .NET 10 和独立的临时服务端数据目录，将注册表写入 `data/catalog`。论坛运行时直接读取随插件分发的快照。

在 Discourse 源码根目录迁移测试数据库并运行插件测试，覆盖蓝图分享、文件校验、收藏权限、版本目录、AI 生成、草稿权限、永久积分和兑换记录。

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vsschematics/spec
```
