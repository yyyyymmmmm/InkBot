# Connector logos

[资源来源索引](README.md) · [InkBot 文档中心](../README.md)

The images in `App/Resources/Assets.xcassets/ConnectorLogos` identify services in
the connector directory, installed list, managed apps and tool settings. The marks belong to
their respective owners. They do not indicate sponsorship or affiliation.

| Artwork | Source |
| --- | --- |
| Ahrefs | [Ahrefs touch icon](https://static.ahrefs.com/apple-touch-icon-192x192.png?v=2) |
| fal, Tavily | [LobeHub Icons](https://github.com/lobehub/lobe-icons) from `@lobehub/icons-static-png` 2.13.0. Original color PNGs for [fal](https://cdn.jsdelivr.net/npm/@lobehub/icons-static-png@2.13.0/light/fal-color.png) and [Tavily](https://cdn.jsdelivr.net/npm/@lobehub/icons-static-png@2.13.0/light/tavily-color.png). See the [MIT license](lobe-icons.md). |
| Brave, Exa, Firecrawl | The `brave`, `exa-icon` and `firecrawl-icon` entries in [@iconify-json/logos 1.2.21](https://www.npmjs.com/package/@iconify-json/logos/v/1.2.21), using the collection’s original SVG bodies and dimensions. See [CC0](https://github.com/gilbarbara/logos/blob/master/LICENSE.txt). |
| Airtable, Asana, Attio, Buildkite, Dropbox, Google Docs, Sentry | [Composio logo service](https://logos.composio.dev/api/airtable), under the lowercase app ID. The exceptions are `googledocs` and `sentry_mcp`. Asana and Google Docs use 256 px PNG exports to retain SVG masks. |
| Atlassian, Confluence, Discord, Google Meet, Grafana, Intercom, Jira, Microsoft Teams, n8n, PayPal, Shopify, Slack, Spotify, Square, Telegram, Todoist, Trello, WhatsApp, Zoom | [SVG Logos by Gil Barbara](https://github.com/gilbarbara/logos), via [@iconify-json/logos 1.2.21](https://www.npmjs.com/package/@iconify-json/logos/v/1.2.21). The collection is [CC0](https://github.com/gilbarbara/logos/blob/master/LICENSE.txt). SVGs use the collection's original paths and view boxes. |
| Stripe | [Stripe favicon](https://images.stripeassets.com/fzn2n1nzq965/1hgcBNd12BfT9VLgbId7By/01d91920114b124fb4cf6d448f9f06eb/favicon.svg) |
| Strava | [Strava touch icon](https://d3nn82uaxijpm6.cloudfront.net/apple-touch-icon-180x180.png?v=dLlWydWlG8) |
| Twilio Docs | [Twilio touch icon](https://www.twilio.com/content/dam/twilio-com/core-assets/social/apple-touch-icon.png) |
| Remaining PNG and JPEG images | Third-party service marks from the [OneDay e11e106 asset catalog](https://github.com/yyyyymmmmm/oneday-app/tree/e11e1061b20c61c6a620879a411c54cb1dbe8c1d/App/Resources/Assets.xcassets). Match each asset name to the corresponding `Brand*.imageset` ignoring case. GitHub uses the standard PNG. See [upstream brand notes](https://github.com/yyyyymmmmm/oneday-app/blob/e11e1061b20c61c6a620879a411c54cb1dbe8c1d/BRAND.md) and [source license](../../App/Resources/OneDay-LICENSE.txt). |

Browser and Files use native SF Symbols. The app resolves known brands from
the packaged asset catalog before consulting a remote logo service.
