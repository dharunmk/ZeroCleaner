import os
import plistlib
import shutil
import stat
import sys
import tkinter as tk
from tkinter import ttk, messagebox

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
        return "0.00 B"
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

class LeftoverCleanerApp:
    def __init__(self, root):
        self.root = root
        self.root.title("Leftover Cleaner")
        self.root.geometry("900x650")
        self.root.configure(bg="#0c0d12")
        
        self.cleanable_items = []
        self.system_items = []
        self.checkbox_vars = {}
        
        self.setup_styles()
        self.build_ui()
        self.perform_scan()

    def setup_styles(self):
        self.style = ttk.Style()
        self.style.theme_use('clam')
        
        # Color definitions
        self.style.configure('TFrame', background='#0c0d12')
        self.style.configure('Sidebar.TFrame', background='#07080b')
        self.style.configure('Card.TFrame', background='#12131a')
        
        # Typography
        self.style.configure('TLabel', background='#0c0d12', foreground='#f5f6f9', font=('Outfit', 11))
        self.style.configure('Sidebar.TLabel', background='#07080b', foreground='#f5f6f9')
        self.style.configure('Card.TLabel', background='#12131a', foreground='#f5f6f9')
        self.style.configure('Header.TLabel', font=('Outfit', 18, 'bold'))
        self.style.configure('Sub.TLabel', font=('Outfit', 10), foreground='#8e8e93')
        self.style.configure('StatLabel.TLabel', font=('Outfit', 9, 'bold'), foreground='#8e8e93')
        self.style.configure('StatVal.TLabel', font=('Outfit', 20, 'bold'), foreground='#ff0080')
        
        # Buttons
        self.style.configure('Action.TButton', font=('Outfit', 11, 'bold'), background='#7928ca', foreground='#ffffff', borderwidth=0)
        self.style.map('Action.TButton', background=[('active', '#8b3dff')])
        
        self.style.configure('Delete.TButton', font=('Outfit', 11, 'bold'), background='#e11d48', foreground='#ffffff', borderwidth=0)
        self.style.map('Delete.TButton', background=[('active', '#f43f5e')])
        
        # Notebook (Tabs)
        self.style.configure('TNotebook', background='#0c0d12', borderwidth=0)
        self.style.configure('TNotebook.Tab', font=('Outfit', 11, 'bold'), background='#12131a', foreground='#8e8e93', padding=(16, 6))
        self.style.map('TNotebook.Tab', background=[('selected', '#0c0d12')], foreground=[('selected', '#ffffff')])

    def build_ui(self):
        # 1. Main Layout Frames
        self.sidebar = ttk.Frame(self.root, style='Sidebar.TFrame', width=260)
        self.sidebar.pack(side=tk.LEFT, fill=tk.Y)
        self.sidebar.pack_propagate(False)
        
        self.main_area = ttk.Frame(self.root)
        self.main_area.pack(side=tk.RIGHT, fill=tk.BOTH, expand=True)
        
        # 2. Sidebar Contents
        brand_lbl = ttk.Label(self.sidebar, text="MacClean", font=('Outfit', 24, 'bold'), foreground='#ff0080', style='Sidebar.TLabel')
        brand_lbl.pack(anchor=tk.W, padx=20, pady=(30, 40))
        
        # Stats Cards
        reclaim_card = ttk.Frame(self.sidebar, style='Card.TFrame')
        reclaim_card.pack(fill=tk.X, padx=15, pady=10)
        reclaim_lbl = ttk.Label(reclaim_card, text="RECLAIMABLE SPACE", style='StatLabel.TLabel')
        reclaim_lbl.pack(anchor=tk.W, padx=12, pady=(12, 4))
        self.reclaim_val = ttk.Label(reclaim_card, text="0.00 B", style='StatVal.TLabel')
        self.reclaim_val.pack(anchor=tk.W, padx=12, pady=(0, 12))
        
        scanned_card = ttk.Frame(self.sidebar, style='Card.TFrame')
        scanned_card.pack(fill=tk.X, padx=15, pady=10)
        scanned_lbl = ttk.Label(scanned_card, text="APPS SCANNED", style='StatLabel.TLabel')
        scanned_lbl.pack(anchor=tk.W, padx=12, pady=(12, 4))
        self.scanned_val = ttk.Label(scanned_card, text="0", style='StatVal.TLabel')
        self.scanned_val.pack(anchor=tk.W, padx=12, pady=(0, 12))
        
        # Action Buttons
        self.scan_btn = ttk.Button(self.sidebar, text="Scan System", style='Action.TButton', command=self.perform_scan)
        self.scan_btn.pack(fill=tk.X, padx=15, pady=(40, 10))
        
        self.delete_btn = ttk.Button(self.sidebar, text="Delete Selected", style='Delete.TButton', command=self.delete_selected)
        self.delete_btn.pack(fill=tk.X, padx=15, pady=10)
        self.delete_btn.state(['disabled'])
        
        # 3. Main Content Contents
        header_lbl = ttk.Label(self.main_area, text="Leftover Cleaner", style='Header.TLabel')
        header_lbl.pack(anchor=tk.W, padx=30, pady=(30, 2))
        sub_lbl = ttk.Label(self.main_area, text="Select and delete residual cache and preference files from uninstalled apps", style='Sub.TLabel')
        sub_lbl.pack(anchor=tk.W, padx=30, pady=(0, 20))
        
        # Notebook for Tabs
        self.notebook = ttk.Notebook(self.main_area)
        self.notebook.pack(fill=tk.BOTH, expand=True, padx=30, pady=(0, 30))
        
        # Tab 1: Cleanable Leftovers
        self.tab_cleanable = ttk.Frame(self.notebook)
        self.notebook.add(self.tab_cleanable, text="Cleanable Leftovers")
        
        # Controls inside Cleanable Tab
        controls_frame = ttk.Frame(self.tab_cleanable)
        controls_frame.pack(fill=tk.X, pady=(10, 5))
        
        self.select_all_var = tk.BooleanVar(value=False)
        self.select_all_cb = tk.Checkbutton(
            controls_frame, text="Select All", variable=self.select_all_var,
            command=self.toggle_select_all, bg="#0c0d12", fg="#f5f6f9",
            selectcolor="#12131a", activebackground="#0c0d12", activeforeground="#f5f6f9",
            font=('Outfit', 11)
        )
        self.select_all_cb.pack(side=tk.LEFT, padx=10)
        
        # Scrollable Canvas for Checkboxes
        self.cleanable_canvas = tk.Canvas(self.tab_cleanable, bg="#0c0d12", highlightthickness=0)
        self.cleanable_scrollbar = ttk.Scrollbar(self.tab_cleanable, orient="vertical", command=self.cleanable_canvas.yview)
        self.cleanable_frame = tk.Frame(self.cleanable_canvas, bg="#0c0d12")
        
        self.cleanable_frame.bind(
            "<Configure>",
            lambda e: self.cleanable_canvas.configure(
                scrollregion=self.cleanable_canvas.bbox("all")
            )
        )
        
        self.cleanable_canvas_win = self.cleanable_canvas.create_window((0, 0), window=self.cleanable_frame, anchor="nw")
        self.cleanable_canvas.configure(yscrollcommand=self.cleanable_scrollbar.set)
        
        # Bind canvas resize to frame width expansion
        self.cleanable_canvas.bind('<Configure>', lambda e: self.cleanable_canvas.itemconfig(self.cleanable_canvas_win, width=e.width))
        
        self.cleanable_scrollbar.pack(side=tk.RIGHT, fill=tk.Y)
        self.cleanable_canvas.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        
        # Tab 2: System Protected
        self.tab_system = ttk.Frame(self.notebook)
        self.notebook.add(self.tab_system, text="System Protected")
        
        info_frame = tk.Frame(self.tab_system, bg="#1d2433", highlightbackground="#2563eb", highlightthickness=1)
        info_frame.pack(fill=tk.X, padx=10, pady=10)
        info_lbl = tk.Label(
            info_frame, 
            text="⚠️ These files belong to system services and are kept intact for your Mac's stability.",
            bg="#1d2433", fg="#93c5fd", font=('Outfit', 10), anchor="w", justify=tk.LEFT
        )
        info_lbl.pack(fill=tk.X, padx=12, pady=8)
        
        # Scrollable Canvas for System List
        self.system_canvas = tk.Canvas(self.tab_system, bg="#0c0d12", highlightthickness=0)
        self.system_scrollbar = ttk.Scrollbar(self.tab_system, orient="vertical", command=self.system_canvas.yview)
        self.system_frame = tk.Frame(self.system_canvas, bg="#0c0d12")
        
        self.system_frame.bind(
            "<Configure>",
            lambda e: self.system_canvas.configure(
                scrollregion=self.system_canvas.bbox("all")
            )
        )
        
        self.system_canvas_win = self.system_canvas.create_window((0, 0), window=self.system_frame, anchor="nw")
        self.system_canvas.configure(yscrollcommand=self.system_scrollbar.set)
        
        self.system_canvas.bind('<Configure>', lambda e: self.system_canvas.itemconfig(self.system_canvas_win, width=e.width))
        
        self.system_scrollbar.pack(side=tk.RIGHT, fill=tk.Y)
        self.system_canvas.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)

    def perform_scan(self):
        import threading
        
        # Reset items
        self.cleanable_items.clear()
        self.system_items.clear()
        self.checkbox_vars.clear()
        self.select_all_var.set(False)
        self.reclaim_val.configure(text="0.00 B")
        self.delete_btn.state(['disabled'])
        self.scan_btn.state(['disabled'])
        
        # Clear UI components
        for widget in self.cleanable_frame.winfo_children():
            widget.destroy()
        for widget in self.system_frame.winfo_children():
            widget.destroy()
            
        # Draw scanning banner
        self.loading_lbl = ttk.Label(self.cleanable_frame, text="Scanning folders and calculating sizes...\nPlease wait.", font=('Outfit', 12, 'italic'))
        self.loading_lbl.pack(pady=50, anchor=tk.CENTER)
        
        threading.Thread(target=self.async_scan, daemon=True).start()

    def async_scan(self):
        apps = scan_installed_apps()
        bundle_ids, app_names, companies = build_app_signatures(apps)
        
        cleanable = []
        system = []
        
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
                        system.append(item_data)
                    else:
                        cleanable.append(item_data)
                        
        cleanable.sort(key=lambda x: x['size_bytes'], reverse=True)
        system.sort(key=lambda x: x['size_bytes'], reverse=True)
        
        self.root.after(0, self.on_scan_complete, len(apps), cleanable, system)

    def on_scan_complete(self, apps_count, cleanable, system):
        if hasattr(self, 'loading_lbl') and self.loading_lbl.winfo_exists():
            self.loading_lbl.destroy()
            
        self.cleanable_items = cleanable
        self.system_items = system
        
        self.scanned_val.configure(text=str(apps_count))
        self.scan_btn.state(['!disabled'])
        
        self.populate_cleanable()
        self.populate_system()
        
    def populate_cleanable(self):
        if not self.cleanable_items:
            empty_lbl = ttk.Label(self.cleanable_frame, text="🎉 No leftover app junk found. System is clean!", font=('Outfit', 12))
            empty_lbl.pack(pady=50, anchor=tk.CENTER)
            return
            
        for index, item in enumerate(self.cleanable_items):
            # Create a card frame for each row
            row_frame = tk.Frame(self.cleanable_frame, bg="#12131a", bd=0)
            row_frame.pack(fill=tk.X, padx=10, pady=4, ipadx=5, ipady=5)
            
            var = tk.BooleanVar(value=False)
            self.checkbox_vars[item['path']] = var
            
            # Checkbutton
            cb = tk.Checkbutton(
                row_frame, variable=var, command=self.update_reclaimable_stats,
                bg="#12131a", selectcolor="#0c0d12", activebackground="#12131a", bd=0
            )
            cb.pack(side=tk.LEFT, padx=10)
            
            # Text details
            details_frame = tk.Frame(row_frame, bg="#12131a")
            details_frame.pack(side=tk.LEFT, fill=tk.BOTH, expand=True, padx=5)
            
            name_lbl = tk.Label(details_frame, text=item['name'], font=('Outfit', 11, 'bold'), fg="#f5f6f9", bg="#12131a", anchor="w")
            name_lbl.pack(fill=tk.X)
            
            path_lbl = tk.Label(details_frame, text=f"[{item['category']}] {item['path']}", font=('Courier', 9), fg="#8e8e93", bg="#12131a", anchor="w", justify=tk.LEFT)
            path_lbl.pack(fill=tk.X)
            
            # Size
            size_lbl = tk.Label(row_frame, text=item['size_str'], font=('Outfit', 11, 'bold'), fg="#ff0080", bg="#12131a", width=12, anchor="e")
            size_lbl.pack(side=tk.RIGHT, padx=15)

    def populate_system(self):
        if not self.system_items:
            empty_lbl = ttk.Label(self.system_frame, text="No system folders scanned.", font=('Outfit', 11))
            empty_lbl.pack(pady=40, anchor=tk.CENTER)
            return
            
        for item in self.system_items:
            row_frame = tk.Frame(self.system_frame, bg="#0d0e15", bd=0)
            row_frame.pack(fill=tk.X, padx=10, pady=4, ipadx=5, ipady=5)
            
            details_frame = tk.Frame(row_frame, bg="#0d0e15")
            details_frame.pack(side=tk.LEFT, fill=tk.BOTH, expand=True, padx=15)
            
            name_lbl = tk.Label(details_frame, text=item['name'], font=('Outfit', 11, 'bold'), fg="#8e8e93", bg="#0d0e15", anchor="w")
            name_lbl.pack(fill=tk.X)
            
            path_lbl = tk.Label(details_frame, text=f"[{item['category']}] {item['path']}", font=('Courier', 9), fg="#555761", bg="#0d0e15", anchor="w", justify=tk.LEFT)
            path_lbl.pack(fill=tk.X)
            
            size_lbl = tk.Label(row_frame, text=item['size_str'], font=('Outfit', 11), fg="#8e8e93", bg="#0d0e15", width=12, anchor="e")
            size_lbl.pack(side=tk.RIGHT, padx=15)

    def toggle_select_all(self):
        val = self.select_all_var.get()
        for var in self.checkbox_vars.values():
            var.set(val)
        self.update_reclaimable_stats()

    def update_reclaimable_stats(self):
        total_reclaimable = 0
        selected_count = 0
        for path, var in self.checkbox_vars.items():
            if var.get():
                selected_count += 1
                # Find size
                for item in self.cleanable_items:
                    if item['path'] == path:
                        total_reclaimable += item['size_bytes']
                        break
                        
        self.reclaim_val.configure(text=format_size(total_reclaimable))
        
        if selected_count > 0:
            self.delete_btn.state(['!disabled'])
        else:
            self.delete_btn.state(['disabled'])

    def delete_selected(self):
        targets = [path for path, var in self.checkbox_vars.items() if var.get()]
        if not targets:
            return
            
        confirm = messagebox.askyesno(
            "Confirm Deletion",
            f"Are you sure you want to permanently delete {len(targets)} selected item(s)?\nThis action cannot be undone."
        )
        if not confirm:
            return
            
        deleted_count = 0
        reclaimed_bytes = 0
        failed_items = []
        
        lib_path = os.path.expanduser('~/Library')
        
        for path in targets:
            abs_path = os.path.abspath(path)
            
            # Security checks
            if not abs_path.startswith(lib_path):
                failed_items.append((path, "Path outside ~/Library"))
                continue
                
            if '.com.apple.containermanagerd.metadata.plist' in abs_path or abs_path == lib_path:
                failed_items.append((path, "Protected system path"))
                continue
                
            if os.path.exists(abs_path):
                size = get_dir_size(abs_path)
                try:
                    safe_delete(abs_path)
                    deleted_count += 1
                    reclaimed_bytes += size
                except Exception as e:
                    failed_items.append((path, str(e)))
            else:
                failed_items.append((path, "Path not found"))
                
        # Show results modal
        msg = f"Cleanup complete!\n\nSuccessfully deleted: {deleted_count} items\nReclaimed: {format_size(reclaimed_bytes)}"
        if failed_items:
            msg += f"\n\nFailed to delete {len(failed_items)} items due to macOS SIP protection or access locks."
            
        messagebox.showinfo("Result", msg)
        
        # Re-run scan to update UI
        self.perform_scan()

def main():
    root = tk.Tk()
    app = LeftoverCleanerApp(root)
    root.mainloop()

if __name__ == '__main__':
    main()
