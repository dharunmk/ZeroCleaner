import os
import plistlib
import json
import shutil
import stat
import sys
import webbrowser
from http.server import HTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse

PORT = 8010

# Locations of applications
APP_DIRS = [
    '/Applications',
    '/System/Applications',
    os.path.expanduser('~/Applications')
]

# Library paths to scan
LIBRARY_DIRS = {
    'Application Support': os.path.expanduser('~/Library/Application Support'),
    'Caches': os.path.expanduser('~/Library/Caches'),
    'Containers': os.path.expanduser('~/Library/Containers'),
    'Group Containers': os.path.expanduser('~/Library/Group Containers'),
    'Saved Application State': os.path.expanduser('~/Library/Saved Application State'),
    'Preferences': os.path.expanduser('~/Library/Preferences'),
    'Logs': os.path.expanduser('~/Library/Logs'),
    'HTTPStorages': os.path.expanduser('~/Library/HTTPStorages'),
}

# Ignore list for system and common tools
IGNORE_PREFIXES = [
    'com.apple.', 'org.apple.', 'com.oracle.', 'org.python.', 
    'com.microsoft.system', 'org.w3c.', 'org.khronos.'
]

IGNORE_NAMES = {
    'com.apple', 'apple', 'system', 'microsoft', 'google', 'adobe', 'oracle',
    'git', 'ssh', 'cargo', 'rust', 'node', 'npm', 'yarn', 'docker', 'homebrew', 
    'brew', 'github', 'jetbrains', 'sublime', 'vscode', 'python', 'pip',
    'python3', 'zsh', 'bash', 'terminal', 'finder', 'safari', 'com.microsoft', 
    'com.google', 'webkit', 'keychains', 'preferences', 'accounts', 'messages',
    'mail', 'addressbook', 'caldav', 'carddav', 'dolly', 'hsync', 'imagent',
    'identityservices', 'syncservices', 'com.android', 'android', 'gemini',
    'antigravity', 'antigravity-cli'
}

def format_size(size_bytes):
    if size_bytes == 0:
        return "0 B"
    for unit in ['B', 'KB', 'MB', 'GB']:
        if size_bytes < 1024.0:
            return f"{size_bytes:.2f} {unit}"
        size_bytes /= 1024.0
    return f"{size_bytes:.2f} TB"

def get_dir_size(path):
    total = 0
    try:
        if os.path.islink(path):
            return 0
        if os.path.isfile(path):
            return os.path.getsize(path)
        for dirpath, dirnames, filenames in os.walk(path):
            for f in filenames:
                fp = os.path.join(dirpath, f)
                if not os.path.islink(fp):
                    try:
                        total += os.path.getsize(fp)
                    except OSError:
                        pass
    except OSError:
        pass
    return total

def get_app_info(app_path):
    info = {
        'path': app_path,
        'name': os.path.splitext(os.path.basename(app_path))[0],
        'bundle_id': None,
        'names': set()
    }
    info['names'].add(info['name'].lower())
    
    plist_path = os.path.join(app_path, 'Contents', 'Info.plist')
    if os.path.exists(plist_path):
        try:
            with open(plist_path, 'rb') as f:
                plist = plistlib.load(f)
                bundle_id = plist.get('CFBundleIdentifier')
                if bundle_id:
                    info['bundle_id'] = bundle_id
                
                exe = plist.get('CFBundleExecutable')
                if exe:
                    info['names'].add(exe.lower())
                
                name = plist.get('CFBundleName')
                if name:
                    info['names'].add(name.lower())
                
                disp_name = plist.get('CFBundleDisplayName')
                if disp_name:
                    info['names'].add(disp_name.lower())
        except Exception:
            pass
    return info

def scan_installed_apps():
    apps = []
    for app_dir in APP_DIRS:
        if not os.path.exists(app_dir):
            continue
        try:
            for item in os.listdir(app_dir):
                if item.endswith('.app'):
                    path = os.path.join(app_dir, item)
                    apps.append(get_app_info(path))
        except OSError:
            pass
    return apps

def build_app_signatures(apps):
    bundle_ids = set()
    app_names = set()
    companies = set()
    
    for app in apps:
        if app['bundle_id']:
            bid = app['bundle_id'].lower()
            bundle_ids.add(bid)
            parts = bid.split('.')
            if len(parts) > 1:
                companies.add(parts[1])
                if len(parts) > 2:
                    companies.add(parts[0] + '.' + parts[1])
        for name in app['names']:
            app_names.add(name)
            clean_name = ''.join(c if c.isalnum() else ' ' for c in name)
            for part in clean_name.split():
                if len(part) > 2:
                    app_names.add(part)
                    
    return bundle_ids, app_names, companies

def is_ignored(name):
    name_lower = name.lower()
    if name_lower in IGNORE_NAMES:
        return True
    for prefix in IGNORE_PREFIXES:
        if name_lower.startswith(prefix):
            return True
    return False

def is_matched(name, bundle_ids, app_names, companies):
    name_lower = name.lower()
    
    if name_lower in app_names:
        return True, "App name match"
        
    if name_lower in bundle_ids:
        return True, "Bundle ID match"
        
    for bid in bundle_ids:
        if name_lower.startswith(bid + '.'):
            return True, f"Sub-bundle of {bid}"
        if bid.startswith(name_lower + '.'):
            return True, f"Parent-bundle of {bid}"
            
    parts = name_lower.split('.')
    if len(parts) > 1:
        company_part = parts[1] if parts[0] in ('com', 'org', 'net') and len(parts) > 1 else parts[0]
        if company_part in companies:
            return True, f"Company match ({company_part})"
        for part in parts:
            if part in app_names:
                return True, f"Bundle component match ({part})"
    else:
        if name_lower in companies:
            return True, f"Company name match ({name_lower})"
            
    clean_name = ''.join(c if c.isalnum() else ' ' for c in name_lower).split()
    for part in clean_name:
        if part in app_names and len(part) > 2:
            return True, f"Contains app name word ({part})"
            
    return False, None

def run_scan():
    apps = scan_installed_apps()
    bundle_ids, app_names, companies = build_app_signatures(apps)
    
    cleanable = []
    system_items = []
    
    for category, lib_dir in LIBRARY_DIRS.items():
        if not os.path.exists(lib_dir):
            continue
        try:
            items = os.listdir(lib_dir)
        except OSError:
            continue
            
        for item in items:
            if item.startswith('.'):
                continue
                
            path = os.path.join(lib_dir, item)
            matched, reason = is_matched(item, bundle_ids, app_names, companies)
            
            if not matched:
                size = get_dir_size(path)
                if size == 0:
                    continue
                    
                item_data = {
                    'name': item,
                    'path': path,
                    'category': category,
                    'size_bytes': size,
                    'size_str': format_size(size)
                }
                
                if is_ignored(item) or 'apple' in item.lower() or 'geoservices' in item.lower():
                    system_items.append(item_data)
                else:
                    cleanable.append(item_data)
                    
    cleanable.sort(key=lambda x: x['size_bytes'], reverse=True)
    system_items.sort(key=lambda x: x['size_bytes'], reverse=True)
    
    return {
        'apps_scanned': len(apps),
        'cleanable': cleanable,
        'system': system_items
    }

def safe_delete(path):
    if not os.path.exists(path) and not os.path.islink(path):
        return
    
    if os.path.isdir(path) and not os.path.islink(path):
        try:
            items = os.listdir(path)
            for item in items:
                if item == ".com.apple.containermanagerd.metadata.plist":
                    continue
                child_path = os.path.join(path, item)
                safe_delete(child_path)
            
            try:
                os.chmod(path, stat.S_IREAD | stat.S_IWRITE | stat.S_IEXEC)
                os.rmdir(path)
            except Exception:
                pass
        except Exception:
            pass
    else:
        try:
            if not os.path.islink(path):
                os.chmod(path, stat.S_IWRITE)
            os.remove(path)
        except Exception:
            pass

class CleanerRequestHandler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass
        
    def do_GET(self):
        parsed_url = urlparse(self.path)
        path = parsed_url.path
        
        if path == '/' or path == '/index.html':
            self.send_response(200)
            self.send_header('Content-Type', 'text/html')
            self.end_headers()
            with open(os.path.join(os.path.dirname(__file__), 'index.html'), 'rb') as f:
                self.wfile.write(f.read())
        elif path == '/style.css':
            self.send_response(200)
            self.send_header('Content-Type', 'text/css')
            self.end_headers()
            with open(os.path.join(os.path.dirname(__file__), 'style.css'), 'rb') as f:
                self.wfile.write(f.read())
        elif path == '/app.js':
            self.send_response(200)
            self.send_header('Content-Type', 'application/javascript')
            self.end_headers()
            with open(os.path.join(os.path.dirname(__file__), 'app.js'), 'rb') as f:
                self.wfile.write(f.read())
        elif path == '/api/scan':
            try:
                results = run_scan()
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps(results).encode('utf-8'))
            except Exception as e:
                self.send_response(500)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps({'error': str(e)}).encode('utf-8'))
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        if self.path == '/api/delete':
            content_length = int(self.headers['Content-Length'])
            post_data = self.rfile.read(content_length)
            
            try:
                data = json.loads(post_data.decode('utf-8'))
                paths = data.get('paths', [])
                
                deleted = []
                failed = []
                reclaimed = 0
                
                for p in paths:
                    lib_path = os.path.expanduser('~/Library')
                    abs_path = os.path.abspath(p)
                    
                    if not abs_path.startswith(lib_path):
                        failed.append({'path': p, 'reason': 'Security violation: Path outside ~/Library'})
                        continue
                        
                    if '.com.apple.containermanagerd.metadata.plist' in abs_path or abs_path == lib_path:
                        failed.append({'path': p, 'reason': 'Protected system path'})
                        continue
                                            
                    if os.path.exists(abs_path):
                        size = get_dir_size(abs_path)
                        try:
                            safe_delete(abs_path)
                            deleted.append(p)
                            reclaimed += size
                        except Exception as e:
                            failed.append({'path': p, 'reason': str(e)})
                    else:
                        failed.append({'path': p, 'reason': 'Path does not exist'})
                        
                response = {
                    'success': True,
                    'deleted': deleted,
                    'failed': failed,
                    'reclaimed_bytes': reclaimed,
                    'reclaimed_str': format_size(reclaimed)
                }
                
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps(response).encode('utf-8'))
            except Exception as e:
                self.send_response(400)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps({'error': str(e)}).encode('utf-8'))
        elif self.path == '/api/shutdown':
            try:
                response = {'success': True, 'message': 'Server shutting down...'}
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps(response).encode('utf-8'))
                
                import threading
                threading.Thread(target=self.server.shutdown).start()
            except Exception as e:
                self.send_response(500)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps({'error': str(e)}).encode('utf-8'))

def main():
    server_address = ('', PORT)
    httpd = HTTPServer(server_address, CleanerRequestHandler)
    print(f"Starting server on http://localhost:{PORT}...", flush=True)
    
    webbrowser.open(f"http://localhost:{PORT}")
    
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping server.", flush=True)
        sys.exit(0)

if __name__ == '__main__':
    main()
