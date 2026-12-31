"""Compile-only signatures for the older local SDK. Do not include these stubs in DEX."""
from pathlib import Path
base=Path(__file__).parent/'stubs/android/bluetooth'
methods={
'BluetoothAdapter': 'static BluetoothAdapter getDefaultAdapter(); boolean isEnabled(); BluetoothDevice getRemoteDevice(String address); BluetoothLeScanner getBluetoothLeScanner()',
'BluetoothGatt':'boolean discoverServices(); List<BluetoothGattService> getServices(); boolean setCharacteristicNotification(BluetoothGattCharacteristic c,boolean on);boolean writeDescriptor(BluetoothGattDescriptor d); boolean readCharacteristic(BluetoothGattCharacteristic c);boolean writeCharacteristic(BluetoothGattCharacteristic c);void disconnect();void close()',
'BluetoothDevice':'String getAddress();BluetoothGatt connectGatt(android.content.Context ctx, boolean autoConnect, BluetoothGattCallback cb)',
'BluetoothGattService':'boolean addCharacteristic(BluetoothGattCharacteristic c); UUID getUuid();BluetoothGattCharacteristic getCharacteristic(UUID id)',
'BluetoothGattCharacteristic':'BluetoothGattService getService();UUID getUuid();byte[] getValue();boolean setValue(byte[] data);int getWriteType();boolean addDescriptor(BluetoothGattDescriptor d);BluetoothGattDescriptor getDescriptor(UUID id)',
'BluetoothGattDescriptor':'UUID getUuid();BluetoothGattCharacteristic getCharacteristic();byte[] getValue();boolean setValue(byte[] data)',
'BluetoothGattCallback':'void onConnectionStateChange(BluetoothGatt g,int status,int state);void onMtuChanged(BluetoothGatt g,int n,int status);void onServicesDiscovered(BluetoothGatt g,int status);void onCharacteristicRead(BluetoothGatt g,BluetoothGattCharacteristic c,int status);void onCharacteristicWrite(BluetoothGatt g,BluetoothGattCharacteristic c,int status);void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c);void onDescriptorWrite(BluetoothGatt g,BluetoothGattDescriptor d,int status)',
'le.ScanRecord':'static ScanRecord parseFromBytes(byte[] data);String getDeviceName()',
'le.ScanResult':'BluetoothDevice getDevice();int getRssi()',
'le.ScanFilter':'boolean matches(ScanResult r)',
'le.ScanCallback':'void onScanResult(int type,ScanResult result);void onScanFailed(int error)',
'le.BluetoothLeScanner':'void startScan(ScanCallback cb);void stopScan(ScanCallback cb)'
}
ctors={'BluetoothGattService':'UUID id,int type','BluetoothGattCharacteristic':'UUID id,int props,int perms','BluetoothGattDescriptor':'UUID id,int perms','ScanResult':'BluetoothDevice dev, ScanRecord rec,int rssi,long time'}
for k,v in methods.items():
    sub,_,cls=k.rpartition('.')
    file=base/sub/(cls+'.java')
    file.parent.mkdir(exist_ok=True,parents=True)
    pkg='android.bluetooth'+('.le' if sub else '')
    src='package '+pkg+'; import android.bluetooth.*; import android.bluetooth.le.*; import java.util.*; public class '+cls+' {\n'
    if cls in ctors: src+='public '+cls+'('+ctors[cls]+') {}\n'
    src+=''.join('public '+m.strip()+' { throw new RuntimeException(); }\n' for m in v.split(';'))
    file.write_text(src+'}\n')
