// Linux-only test. Compile this alongside the probe with GattFixture.check(thisActivity, result).
package io.tinydroid.deviceprobe;
import android.app.Activity;
import android.bluetooth.*;
import android.bluetooth.le.ScanResult;
import java.util.UUID;
final class GattFixture extends BluetoothGattCallback {
    static void check(Activity activity, ScanResult result) {
        if ("02:11:22:33:44:55".equals(result.getDevice().getAddress()))
            result.getDevice().connectGatt(activity,false,new GattFixture());
    }
    public void onConnectionStateChange(BluetoothGatt g,int status,int state){
        if (state==2 && status==0) g.discoverServices();
    }
    public void onServicesDiscovered(BluetoothGatt g,int status) {
        if(status==0) g.readCharacteristic(g.getServices().get(0).getCharacteristic(UUID.fromString("0000abcd-0000-1000-8000-00805f9b34fb")));
    }
    public void onCharacteristicRead(BluetoothGatt g,BluetoothGattCharacteristic c,int status){
        if(status==0 && c.getValue()[0]==1) {
            c.setValue(new byte[]{2});
            g.writeCharacteristic(c);
        }
    }
    public void onCharacteristicWrite(BluetoothGatt g,BluetoothGattCharacteristic c,int status) {
        if(status==0 && g.setCharacteristicNotification(c,true)){
            BluetoothGattDescriptor d=c.getDescriptor(UUID.fromString("00002902-0000-1000-8000-00805f9b34fb"));
            d.setValue(new byte[]{1,0});
            g.writeDescriptor(d);
        }
    }
    boolean subscribed;
    public void onDescriptorWrite(BluetoothGatt g,BluetoothGattDescriptor d,int status) {
        subscribed=status==0;
    }
    public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c) {
        if(subscribed && c.getValue()[0]==3) android.util.Log.i("DeviceProbe","GATT_OK");
        g.close();
    }
}
