# 寄几记-你的消费记录与规划小助手 官网

用于网站 ICP 备案和 App 上架的纯静态站点。没有构建步骤，不引用外部字体、图标库、CDN 或统计脚本，整个目录可以直接上传到任何静态服务器。

## 本地预览

```bash
python -m http.server 8123 --directory website
```

打开 `http://localhost:8123/`。全部页面和资源都在 `website/` 内。

## 页面

| 文件 | 用途 |
| --- | --- |
| `index.html` | 首页：产品介绍、自动记账来源、界面截图、能力清单、三步上手、隐私摘要、FAQ 摘要 |
| `faq.html` | 常见问题：数据与隐私、支持范围、权限、使用与对账 |
| `privacy.html` | 隐私政策全文，与 App 内 `2026-11-18` 版本一致 |
| `terms.html` | 用户协议 |
| `404.html` | 404 页面，Nginx 通过 `error_page` 指向它 |

## 上线前必须替换

1. **域名**：全站把 `https://example.com` 换成实际域名（canonical、Open Graph、sitemap、robots）。
2. **截图**：`assets/screenshots/` 里补上 `home.png`、`ledger.png`、`accounts.png`。建议从模拟器或真机截 1080×2400（9:20），页面会按 `object-fit: cover` 裁进手机外框。

## 已定稿信息

- 网站名称：`寄几记-你的消费记录与规划小助手`（ICP 备案填写的名称；全站 title、og:site_name、页脚与 JSON-LD 与之一致，顶栏保留短名 `寄几记`）
- 域名：`https://jjji.online`
- 联系邮箱：`732100212@qq.com`
- 网站备案号：全站页脚展示 `浙ICP备2026108598号-2`，链接指向 `https://beian.miit.gov.cn/`。
- App 备案号：`浙ICP备2026108598号-1A`，在 App「设置」页底部悬挂并链接到 `https://beian.miit.gov.cn/`，文案常量在 `lib/core/app_filing.dart`。

主体或联系方式变更时，全站同步替换即可：

```bash
grep -rl "732100212@qq.com" website | xargs sed -i 's#732100212@qq.com#新邮箱#g'
grep -rl "浙ICP备2026108598号-2" website | xargs sed -i 's#浙ICP备2026108598号-2#新备案号#g'
```

## 部署

站点已上线到 `https://jjji.online`（服务器目录 `/var/www/jjji/`，nginx 站点配置是服务器上的 `/etc/nginx/conf.d/jjji.conf`）。日常更新跑仓库脚本即可：

```bash
tool/deploy_website.sh            # rsync 上传 + nginx -t/reload + 线上冒烟
tool/deploy_website.sh --dry-run  # 只看会传什么
tool/deploy_website.sh --verify   # 只跑线上冒烟
```

换服务器时再手动搬 nginx 站点配置（参考 `nginx.conf.example`，线上那份还要保留 `/updates` 路由），然后把 `website/README.md` 的服务器地址和域名占位换掉。

要点：

- 站点根指向 `website/`，首页是 `index.html`。
- `error_page 404 /404.html` 指向同目录的 404 页。
- 页面 HTML 不长缓存，`assets/` 可以短缓存；换图后文件名不变时记得刷新浏览器缓存。
- 上线后尽快配 HTTPS。备案期间 HTTP 即可，通过后建议 301 到 HTTPS。

## 备案流程（个人主体）

1. 注册域名并完成实名认证，通常需要 2–3 个工作日。
2. 在服务器提供商处取得备案服务号（自有服务器需确认服务商支持备案）。
3. 提交网站备案：主体为个人时，网站名称 3 个字符以上，不含「公司」「商城」「支付」等词；站点不要出现经营性内容。
4. 审核通过后，把备案号填进页脚并链接到 `https://beian.miit.gov.cn/`。
5. 提交 App 备案，材料包括：包名 `online.jjji.flowledger`、签名 MD5/SHA1、隐私政策公网 URL、主体证件。

## 设计说明

- 配色与圆角取自 App 默认主题 `assets/themes/ios.json`：主色 `#007AFF`，浅色底 `#F2F2F7`，深色底 `#000000`，卡片圆角 24px。
- 玻璃卡片用 `backdrop-filter: blur(24px) saturate(180%)`，浏览器不支持时自动退化为纯色卡片。
- 字体只使用系统中文栈，避免外部字体请求和大陆访问延迟。
- 浅色 / 深色跟随 `prefers-color-scheme`；动效只在允许动效时启用，并尊重 `prefers-reduced-motion`。
