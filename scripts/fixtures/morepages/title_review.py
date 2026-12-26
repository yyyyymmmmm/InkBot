"""Optional isolated iPhone title and agent space scenarios. No real account is used."""
import os

ENABLED = os.environ.get('HQN_TITLE_REVIEW') == '1'
RPC_METHODS = ('session.title',) if ENABLED else ()
SID = 'demo-review-label'
BASE = '产品评审｜界面与交互体验检查｜'


def seed():
    if not ENABLED:
        return
    stamp = ctx.pages.minute(ctx.pages.local(ctx.pages.T0)).timestamp()
    rows = [
        (BASE + '0728', '已整理这次评审的三条建议。'),
        (BASE + '0729', '下一轮将重点检查大字号和深色模式。'),
        ('网站巡检', '检查了七个站点。'),
        ('季度报告', '已整理第一版。'),
        ('自动化脚本', '六个测试全部通过。'),
        ('本周日程', '已加入三场会议。'),
        ('邮件摘要', '有两封需要回复。'),
        ('资料备份', '已备份 26 份文件。'),
    ]
    for i, (title, summary) in enumerate(rows):
        ctx.pages.add_session(SID if not i else SID + str(i), 'research', title, [
            {'role': 'user', 'content': '帮我整理一下进展。'},
            {'role': 'assistant', 'content': summary},
        ], stamp - 5 - i * 14)


def rename(title):
    clean = ' '.join(title.split())
    if len(clean) > 100:
        raise ValueError(f'Title too long ({len(clean)} chars, max 100)')
    with ctx.lock:
        ctx.pages.SESSIONS[SID]['title'] = clean
    return {'title': clean}


def rpc(method, params):
    if not ENABLED or ctx.pages.find_session(params.get('session_id')) != SID:
        return None
    ctx.keys(params, {'session_id', 'title', 'profile'})
    if 'title' not in params:
        return {'title': ctx.pages.SESSIONS[SID]['title']}
    try:
        return rename(params['title'])
    except ValueError as error:
        ctx.refuse(4022, str(error))


def rest(method, path, query, body, handler):
    if not ENABLED:
        return None
    route = '/api/sessions/' + SID
    if method == 'GET' and path == route + '/mutation-snapshot':
        return 200, {'exists': True, 'runtime_revision': 0, 'runtime_generation': 0}
    if method == 'PATCH' and path == route and 'title' in body:
        try:
            return 200, rename(body['title'])
        except ValueError as error:
            return 400, {'detail': str(error)}
