// App state
let scanData = {
    cleanable: [],
    system: []
};
let selectedPaths = new Set();

// DOM Elements
const scanBtn = document.getElementById('scan-btn');
const deleteBtn = document.getElementById('delete-btn');
const shutdownBtn = document.getElementById('shutdown-btn');
const reclaimableSizeEl = document.getElementById('reclaimable-size');
const appsScannedCountEl = document.getElementById('apps-scanned-count');
const cleanableBadge = document.getElementById('cleanable-badge');
const systemBadge = document.getElementById('system-badge');
const cleanableList = document.getElementById('cleanable-list');
const systemList = document.getElementById('system-list');
const loader = document.getElementById('loader');
const selectAllCheckbox = document.getElementById('select-all');
const tabButtons = document.querySelectorAll('.tab-btn');
const tabContents = document.querySelectorAll('.tab-content');
const successModal = document.getElementById('success-modal');
const reclaimedMessage = document.getElementById('reclaimed-message');
const closeModalBtn = document.getElementById('close-modal-btn');

// Initialize event listeners
document.addEventListener('DOMContentLoaded', () => {
    scanBtn.addEventListener('click', performScan);
    deleteBtn.addEventListener('click', deleteSelected);
    shutdownBtn.addEventListener('click', shutdownServer);
    selectAllCheckbox.addEventListener('change', handleSelectAll);
    closeModalBtn.addEventListener('click', () => successModal.classList.add('hidden'));
    
    // Tab switching
    tabButtons.forEach(btn => {
        btn.addEventListener('click', () => {
            tabButtons.forEach(b => b.classList.remove('active'));
            tabContents.forEach(c => c.classList.remove('active'));
            
            btn.classList.add('active');
            const tabId = `tab-${btn.dataset.tab}`;
            document.getElementById(tabId).classList.add('active');
        });
    });
    
    // Auto-run scan on start
    performScan();
});

// Format byte size to string
function formatBytes(bytes) {
    if (bytes === 0) return '0.00 B';
    const k = 1024;
    const sizes = ['B', 'KB', 'MB', 'GB', 'TB'];
    const i = Math.floor(Math.log(bytes) / Math.log(k));
    return parseFloat((bytes / Math.pow(k, i)).toFixed(2)) + ' ' + sizes[i];
}

// Perform Scan
async function performScan() {
    loader.classList.remove('hidden');
    selectedPaths.clear();
    selectAllCheckbox.checked = false;
    updateDeleteButtonState();
    
    try {
        const response = await fetch('/api/scan');
        if (!response.ok) throw new Error('Scan failed');
        
        scanData = await response.json();
        
        // Update stats
        appsScannedCountEl.textContent = scanData.apps_scanned;
        cleanableBadge.textContent = scanData.cleanable.length;
        systemBadge.textContent = scanData.system.length;
        
        // Render Tables
        renderCleanableTable();
        renderSystemTable();
        updateReclaimableSpace();
        
    } catch (error) {
        console.error('Error scanning:', error);
        alert('An error occurred while scanning your folders. Please check the terminal output.');
    } finally {
        loader.classList.add('hidden');
    }
}

// Render Cleanable Items
function renderCleanableTable() {
    if (scanData.cleanable.length === 0) {
        cleanableList.innerHTML = `
            <tr>
                <td colspan="5" class="empty-state">
                    <svg class="empty-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5">
                        <path d="M22 11.08V12a10 10 0 1 1-5.93-9.14"></path>
                        <polyline points="22 4 12 14.01 9 11.01"></polyline>
                    </svg>
                    <p>No leftover app junk found. Your system is perfectly clean!</p>
                </td>
            </tr>
        `;
        return;
    }
    
    cleanableList.innerHTML = scanData.cleanable.map((item, index) => {
        const isChecked = selectedPaths.has(item.path);
        return `
            <tr>
                <td>
                    <label class="checkbox-container">
                        <input type="checkbox" class="item-checkbox" data-path="${item.path}" ${isChecked ? 'checked' : ''}>
                        <span class="checkmark"></span>
                    </label>
                </td>
                <td class="app-name-cell">${escapeHtml(item.name)}</td>
                <td class="category-cell"><span>${escapeHtml(item.category)}</span></td>
                <td class="size-cell">${item.size_str}</td>
                <td class="path-cell">${escapeHtml(item.path)}</td>
            </tr>
        `;
    }).join('');
    
    // Add event listeners to individual checkboxes
    document.querySelectorAll('.item-checkbox').forEach(checkbox => {
        checkbox.addEventListener('change', (e) => {
            const path = e.target.dataset.path;
            if (e.target.checked) {
                selectedPaths.add(path);
            } else {
                selectedPaths.delete(path);
                selectAllCheckbox.checked = false;
            }
            updateReclaimableSpace();
            updateDeleteButtonState();
        });
    });
}

// Render System Protected Items
function renderSystemTable() {
    if (scanData.system.length === 0) {
        systemList.innerHTML = `
            <tr>
                <td colspan="4" class="empty-state">
                    <p>No system files analyzed.</p>
                </td>
            </tr>
        `;
        return;
    }
    
    systemList.innerHTML = scanData.system.map(item => `
        <tr class="empty-row">
            <td class="app-name-cell" style="color: var(--text-secondary);">${escapeHtml(item.name)}</td>
            <td class="category-cell"><span>${escapeHtml(item.category)}</span></td>
            <td class="size-cell" style="color: var(--text-secondary);">${item.size_str}</td>
            <td class="path-cell" style="opacity: 0.6;">${escapeHtml(item.path)}</td>
        </tr>
    `).join('');
}

// Select All Handler
function handleSelectAll(e) {
    const isChecked = e.target.checked;
    const checkboxes = document.querySelectorAll('.item-checkbox');
    
    checkboxes.forEach(cb => {
        cb.checked = isChecked;
        const path = cb.dataset.path;
        if (isChecked) {
            selectedPaths.add(path);
        } else {
            selectedPaths.delete(path);
        }
    });
    
    updateReclaimableSpace();
    updateDeleteButtonState();
}

// Update Reclaimable Space Card
function updateReclaimableSpace() {
    let totalBytes = 0;
    scanData.cleanable.forEach(item => {
        if (selectedPaths.has(item.path)) {
            totalBytes += item.size_bytes;
        }
    });
    reclaimableSizeEl.textContent = formatBytes(totalBytes);
}

// Enable/Disable delete button
function updateDeleteButtonState() {
    deleteBtn.disabled = selectedPaths.size === 0;
}

// Delete Selected
async function deleteSelected() {
    if (selectedPaths.size === 0) return;
    
    const count = selectedPaths.size;
    if (!confirm(`Are you sure you want to permanently delete the ${count} selected leftover item(s)? This action cannot be undone.`)) {
        return;
    }
    
    loader.classList.remove('hidden');
    
    try {
        const response = await fetch('/api/delete', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json'
            },
            body: JSON.stringify({
                paths: Array.from(selectedPaths)
            })
        });
        
        if (!response.ok) throw new Error('Deletion failed');
        
        const result = await response.json();
        
        // Show success modal
        reclaimedMessage.textContent = `Reclaimed ${result.reclaimed_str} of disk space by deleting ${result.deleted.length} item(s).`;
        successModal.classList.remove('hidden');
        
        // Re-run scan to update UI
        await performScan();
        
    } catch (error) {
        console.error('Error deleting items:', error);
        alert('An error occurred while deleting leftovers. Some files could not be removed.');
    } finally {
        loader.classList.add('hidden');
    }
}

// Utility to escape HTML and prevent XSS
function escapeHtml(str) {
    if (!str) return '';
    return str
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;")
        .replace(/'/g, "&#039;");
}

// Shutdown Server
async function shutdownServer() {
    if (!confirm('Are you sure you want to stop the cleaner application and close the server connection?')) {
        return;
    }
    
    try {
        await fetch('/api/shutdown', { method: 'POST' });
    } catch (e) {
        // Ignored since the server will close the connection abruptly
    }
    
    // Display shutdown page
    document.body.innerHTML = `
        <div style="
            display: flex;
            flex-direction: column;
            justify-content: center;
            align-items: center;
            height: 100vh;
            text-align: center;
            font-family: 'Outfit', sans-serif;
            background: #08090f;
            color: #f5f6f9;
        ">
            <div style="
                background: rgba(255, 255, 255, 0.03);
                border: 1px solid rgba(255, 255, 255, 0.06);
                border-radius: 24px;
                padding: 40px;
                box-shadow: 0 20px 40px rgba(0,0,0,0.5);
                max-width: 400px;
            ">
                <svg style="width: 48px; height: 48px; color: #ff0080; margin-bottom: 20px;" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
                    <path d="M18.36 6.64a9 9 0 1 1-12.73 0"></path>
                    <line x1="12" y1="2" x2="12" y2="12"></line>
                </svg>
                <h2 style="font-size: 24px; margin-bottom: 10px;">Server Stopped</h2>
                <p style="color: #8f94a8; font-size: 15px; line-height: 1.5;">The Mac Cleaner application has been successfully shut down. You can now close this browser tab.</p>
            </div>
        </div>
    `;
}
