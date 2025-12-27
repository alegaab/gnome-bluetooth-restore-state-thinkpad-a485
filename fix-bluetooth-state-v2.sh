#!/bin/bash

# Fix Bluetooth state persistence on CachyOS ThinkPad A485
# This approach works around the suspend/resume Bluetooth power issue

echo "=== Fixing Bluetooth State Persistence (v2) ==="

# Step 1: Set AutoEnable to false (prevents force-enable on boot)
echo "1. Setting AutoEnable=false in /etc/bluetooth/main.conf..."
sudo sed -i 's/^AutoEnable=true/AutoEnable=false/' /etc/bluetooth/main.conf

# Step 2: Remove the broken systemd service if it exists
echo "2. Removing old bluetooth-state-restore service..."
sudo systemctl disable bluetooth-state-restore.service 2>/dev/null || true
sudo rm -f /etc/systemd/system/bluetooth-state-restore.service

# Step 3: Create a working suspend/resume hook
echo "3. Creating improved suspend hook..."
sudo tee /usr/lib/systemd/system-sleep/bluetooth-state-v2 > /dev/null << 'EOF'
#!/bin/bash

STATE_FILE="/tmp/bluetooth-was-on"

case $1 in
    pre)
        # Before suspend: save the current bluetooth power state
        if bluetoothctl show | grep -q "Powered: yes"; then
            echo "Bluetooth is ON before suspend, saving state"
            touch "$STATE_FILE"
        else
            echo "Bluetooth is OFF before suspend, removing state file"
            rm -f "$STATE_FILE"
        fi
        ;;
    post)
        # After resume: restore bluetooth power state
        sleep 2  # Wait for system to settle
        
        if [ -f "$STATE_FILE" ]; then
            echo "Restoring Bluetooth to ON state after resume"
            rfkill unblock bluetooth
            sleep 1
            bluetoothctl power on
        else
            echo "Keeping Bluetooth OFF after resume"
            bluetoothctl power off
            rfkill block bluetooth
        fi
        ;;
esac
EOF

sudo chmod +x /usr/lib/systemd/system-sleep/bluetooth-state-v2

# Step 4: Remove the old hook and replace
echo "4. Replacing old suspend hook..."
sudo rm -f /usr/lib/systemd/system-sleep/bluetooth-state

# Step 5: Create a boot service that reads rfkill state properly
echo "5. Creating boot bluetooth state service..."
sudo tee /etc/systemd/system/bluetooth-boot-state.service > /dev/null << 'EOF'
[Unit]
Description=Restore Bluetooth state at boot
After=bluetooth.service systemd-rfkill.service
Wants=bluetooth.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/bash -c '
# Wait for bluetooth service to be ready
sleep 3

# Check rfkill state files - if any bluetooth device was unblocked, turn on
BT_SHOULD_BE_ON=false
for file in /var/lib/systemd/rfkill/*bluetooth*; do
    if [ -f "$file" ] && [ "$(cat "$file" 2>/dev/null)" = "0" ]; then
        BT_SHOULD_BE_ON=true
        break
    fi
done

if [ "$BT_SHOULD_BE_ON" = "true" ]; then
    echo "Boot: Restoring Bluetooth to ON"
    rfkill unblock bluetooth
    sleep 1
    bluetoothctl power on
else
    echo "Boot: Keeping Bluetooth OFF"
    bluetoothctl power off
fi
'

[Install]
WantedBy=multi-user.target
EOF

# Step 6: Enable the boot service
echo "6. Enabling bluetooth boot state service..."
sudo systemctl daemon-reload
sudo systemctl enable bluetooth-boot-state.service

echo "=== Setup Complete ==="
echo ""
echo "Changes made:"
echo "- Set AutoEnable=false in /etc/bluetooth/main.conf"
echo "- Created bluetooth-state-v2 suspend/resume hook"
echo "- Created bluetooth-boot-state.service for boot restoration"
echo ""
echo "How it works:"
echo "- Before suspend: Saves whether Bluetooth was on/off to /tmp/bluetooth-was-on"
echo "- After resume: Restores Bluetooth to saved state"
echo "- At boot: Reads rfkill files to restore state"
echo ""
echo "To test:"
echo "1. Turn Bluetooth ON, then suspend/resume - should stay ON"
echo "2. Turn Bluetooth OFF, then suspend/resume - should stay OFF"
echo "3. Reboot to test boot state restoration"