#!/bin/zsh
set -u
SCRIPT_DIR="${0:A:h}"
python3 - "$SCRIPT_DIR" "${1:-}" <<'PY'
import datetime
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
from urllib.parse import urlparse

def save_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix='.api-config-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.write('\n')
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

try:
    root = Path(sys.argv[1])
    source = root / 'Claude-API.json'
    config = json.loads(source.read_text())
    base = config['base_url'].strip().rstrip('/')
    key = config['api_key'].strip()
    if urlparse(base).scheme != 'https' or not urlparse(base).hostname:
        raise ValueError('base_url 必须是有效的 HTTPS 接口地址。')
    if not key or any(c.isspace() for c in key):
        raise ValueError('请在 Claude-API.json 的 api_key 中填写有效密钥。')
    global_path = Path.home() / '.claude/settings.json'
    local_path = root / '.claude/settings.local.json'
    pending = []
    for path in (global_path, local_path):
        data = json.loads(path.read_text()) if path.exists() else {}
        env = data.setdefault('env', {})
        env.pop('ANTHROPIC_API_KEY', None)
        env.pop('CLAUDE_CODE_OAUTH_TOKEN', None)
        env['ANTHROPIC_BASE_URL'] = base
        env['ANTHROPIC_AUTH_TOKEN'] = key
        pending.append((path, data))
    vscode_path = Path.home() / 'Library/Application Support/Code/User/settings.json'
    vscode = json.loads(vscode_path.read_text()) if vscode_path.exists() else {}
    variables = vscode.get('claudeCode.environmentVariables', [])
    if not isinstance(variables, list):
        raise ValueError('VS Code 的 claudeCode.environmentVariables 格式异常，未修改配置。')
    replaced = {'ANTHROPIC_BASE_URL', 'ANTHROPIC_AUTH_TOKEN',
                'ANTHROPIC_API_KEY', 'CLAUDE_CODE_OAUTH_TOKEN'}
    variables = [v for v in variables if not isinstance(v, dict) or v.get('name') not in replaced]
    variables.extend([
        {'name': 'ANTHROPIC_BASE_URL', 'value': base},
        {'name': 'ANTHROPIC_AUTH_TOKEN', 'value': key},
    ])
    vscode['claudeCode.environmentVariables'] = variables
    pending.append((vscode_path, vscode))
    if sys.argv[2] == '--check':
        print('检查通过：Key 文件、Claude 全局配置、VS Code 用户配置均可读取并合并。')
        print('检查模式未写入任何配置，尚未测试接口连接。')
        sys.exit(0)

    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f')
    for path, _ in pending:
        if path.exists():
            backup = path.with_name(path.stem + '.backup-' + stamp + '.json')
            shutil.copy2(path, backup)
            backup.chmod(0o600)
    for path, data in pending:
        save_json(path, data)
    source.chmod(0o600)
    print('已配置 Claude Code 全局 API 和 VS Code 用户级 API，并保留原有其他设置。')
    print('所有项目默认使用此 API；项目内已有的其他接口配置可能覆盖全局设置。')
    print('请完全退出 VS Code 后重新打开，新建 Claude 会话，用 /status 检查。')
    print('以后更换密钥：编辑 Claude-API.json，再双击本文件。')
except Exception as exc:
    print('配置未完成：' + str(exc).replace(locals().get('key', '') or '\0', '[REDACTED]'))
    sys.exit(1)
PY
result=$?
if [[ "${1:-}" != "--check" ]]; then
  read "?按回车关闭窗口。"
fi
exit $result
