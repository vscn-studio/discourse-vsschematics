# 复古物语建筑蓝图库

**简体中文** | [English](README.en.md)

在 Discourse 论坛打开 `/schematics`，浏览玩家分享的复古物语建筑蓝图。点开预览卡片，拖动旋转带纹理的 3D 模型，放大查看建筑细节。你还可以查看建筑尺寸、方块数、材料种类、游戏版本和模组依赖，并下载完整的 BuildWright 蓝图。

[项目仓库](https://github.com/vscn-studio/discourse-vsschematics) · [问题反馈](https://github.com/vscn-studio/discourse-vsschematics/issues) · [BuildWright 模组页](https://mods.vintagestory.at/buildwright)

## 浏览与收藏

- 从论坛侧边栏进入「建筑蓝图库」，按建筑名称或蓝图作者搜索。能访问论坛的访客可以查看详情、复制分享链接和下载 `.vsbp`。
- 登录后，点击卡片或详情页上的书签即可收藏，再点一次取消收藏。在「我的收藏」中也可以搜索。
- 详情页分别显示导出文件中的蓝图作者和发布蓝图的论坛账号。分享者、版主和管理员可以删除蓝图，同时移除关联的文件和收藏记录。

## 从游戏分享蓝图

1. 在游戏中使用具备轻量 3D 预览导出功能的 BuildWright。打开蓝图库、工作台或编辑器的「保存 / 导出」窗口，点击 **导出文件（轻量 3D 预览）**。
2. 登录论坛，在「建筑蓝图库」点击 **分享蓝图**，选中 `VintagestoryData/Buildwright/Exports/<蓝图名>/` 整个文件夹。使用文件多选时，一次选中该文件夹内的全部文件。
3. 点击 **分享蓝图** 提交。校验通过后会打开详情页，点击 **复制链接** 即可分享，点击 **下载 .vsbp** 可取回原始蓝图。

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

在 Discourse 源码根目录执行以下命令。已有本地源码时，可直接将插件目录放在 `plugins/discourse-vsschematics`，从迁移步骤开始。迁移后重启 Rails 和前端开发服务，访问 `/schematics`。

```sh
git clone https://github.com/vscn-studio/discourse-vsschematics.git plugins/discourse-vsschematics
RAILS_ENV=development LOAD_PLUGINS=1 bundle exec rake db:migrate
```

## 站点设置与备份

在管理员站点设置中搜索 `vsschematics`。

| 设置                          | 默认值 | 用途                                               |
| ----------------------------- | ------ | -------------------------------------------------- |
| `vsschematics_enabled`        | `true` | 启用侧边栏入口、蓝图库页面和文件接口。             |
| `vsschematics_max_package_mb` | `32`   | 单份导出所有文件合计的 MiB 上限，可设为 1 至 128。 |

如果上传返回 HTTP 413，请检查反向代理的请求体大小限制。它需要容纳整份导出以及 multipart 表单开销。蓝图、网格、图集、元数据和收藏均保存在论坛的 PostgreSQL 数据库中，随数据库备份一起恢复。

## 开发测试

在 Discourse 源码根目录迁移测试数据库并运行请求测试，覆盖文件夹上传、损坏文件校验、原文件下载、收藏和删除权限。

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vsschematics/spec/requests
```
