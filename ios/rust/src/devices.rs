// All callbacks into the guest run on its single VM thread. Never pass an iOS
// pointer to guest code or keep a Java object reference across GC.
use super::*;
use std::cell::{Cell,RefCell};
use tinydroid_core::vm::{Vm,Nats,Trap,NRes};
const CLASS:&str="Ltinydroid/AppleDevices;";
thread_local! {
    static ON:Cell<bool>=const {Cell::new(false)};
    static PHOTO:RefCell<Vec<u8>>=const {RefCell::new(Vec::new())};
}
fn call(vm:&mut Vm,name:&str,sig:&str,args:&[u32])->NRes {
    let c=vm.boot(CLASS);
    let Some(m)=vm.try_method(c,name,sig) else {return Err(Trap::New("Ljava/lang/UnsupportedOperationException;",name.to_string()))};
    Err(Trap::call(m,args))
}
fn object(vm:&mut Vm,cls:&str)->NRes {
    let c=vm.boot(cls);
    vm.ensure_init(vm.t(),c)?;
    Ok(vm.heap.new_obj(c) as u64)
}
pub fn register(n:&mut Nats) {
    ON.set(false);
    PHOTO.with(|v| *v.borrow_mut()=vec![]);
    n.class(CLASS);
    n.n("takeBytes",|vm,_| PHOTO.with(|v| Ok(vm.arr_bytes(&v.take()) as u64)));
    n.n("adapterObject",|vm,_|object(vm,"Landroid/bluetooth/BluetoothAdapter;"));
    n.n("scannerObject",|vm,_|object(vm,"Landroid/bluetooth/le/BluetoothLeScanner;"));
    n.n("gattObject",|vm,_|object(vm,"Landroid/bluetooth/BluetoothGatt;"));
    n.n("remoteObject",|vm,a|{
        let d=object(vm,"Landroid/bluetooth/BluetoothDevice;")? as u32;
        vm.set_field(d,"mAddress",a.r(0) as u64);
        Ok(d as u64)
    });
    n.n("radio",|_,_|Ok(ON.get() as u64));
    n.n("request",|vm,a|{
        if a.r(0)!=0 {
            let s=vm.str_get(a.r(0));
            if s.len()<8192 {vm.ext.fw.cmds.push(format!("ios-device {s}"));}
        }
        Ok(0)
    });
    n.class("Ltinydroid/Pm;");
    n.hook("hasSystemFeature(Ljava/lang/String;I)Z",|vm,a|{
        if a.r(1)!=0 && a.i(2)<=0 && vm.str_get(a.r(1))=="android.hardware.bluetooth_le" {
            return call(vm,"supportsBLE","()Z",&[])
        }
        Ok(0)
    });
    n.class("Landroid/app/Activity;");
    for sig in ["startActivityForResult(Landroid/content/Intent;I)V","startActivityForResult(Landroid/content/Intent;ILandroid/os/Bundle;)V"] {
        n.hook(sig,|vm,a|{
            if a.r(1)==0 {return Ok(0)}
            let action=vm.get_field(a.r(1),"mAction") as u32;
            if action!=0 && vm.str_get(action)=="android.media.action.IMAGE_CAPTURE" {
                return call(vm,"picture","(Landroid/app/Activity;Landroid/content/Intent;I)V",&[a.r(0),a.r(1),a.u(2)])
            }
            Ok(0)
        });
    }
    n.class("Landroid/bluetooth/BluetoothManager;");
    n.n("getAdapter()Landroid/bluetooth/BluetoothAdapter;",|vm,_|call(vm,"adapter","()Landroid/bluetooth/BluetoothAdapter;",&[]));
    n.class("Landroid/bluetooth/BluetoothAdapter;");
    n.n("getDefaultAdapter()Landroid/bluetooth/BluetoothAdapter;",|vm,_|call(vm,"adapter","()Landroid/bluetooth/BluetoothAdapter;",&[]));
    n.n("isEnabled()Z",|_,_|Ok(ON.get() as u64));
    n.n("isLeEnabled()Z",|_,_|Ok(ON.get() as u64));
    for s in ["getLeState()I","getState()I"] { n.n(s,|_,_|Ok(if ON.get(){12}else{10})); }
    for s in ["isOffloadedFilteringSupported()Z","isOffloadedScanBatchingSupported()Z","isMultipleAdvertisementSupported()Z","isLeExtendedAdvertisingSupported()Z","enable()Z","disable()Z"] { n.n(s,|_,_|Ok(0)); }
    for s in ["getBluetoothLeAdvertiser","getName","getAddress"] {n.n(s,|_,_|Ok(0));}
    n.n("getBluetoothLeScanner()Landroid/bluetooth/le/BluetoothLeScanner;",|vm,_|call(vm,"scanner","()Landroid/bluetooth/le/BluetoothLeScanner;",&[]));
    n.n("getRemoteDevice(Ljava/lang/String;)Landroid/bluetooth/BluetoothDevice;",|vm,a|call(vm,"remote","(Ljava/lang/String;)Landroid/bluetooth/BluetoothDevice;",&[a.r(1)]));
    n.class("Landroid/bluetooth/le/BluetoothLeScanner;");
    n.n("startScan(Landroid/bluetooth/le/ScanCallback;)V",|vm,a|call(vm,"scan","(Ljava/util/List;Landroid/bluetooth/le/ScanCallback;)V",&[0,a.r(1)]));
    n.n("startScan(Ljava/util/List;Landroid/bluetooth/le/ScanSettings;Landroid/bluetooth/le/ScanCallback;)V",|vm,a|call(vm,"scan","(Ljava/util/List;Landroid/bluetooth/le/ScanCallback;)V",&[a.r(1),a.r(3)]));
    n.n("stopScan(Landroid/bluetooth/le/ScanCallback;)V",|vm,a|call(vm,"stop","(Landroid/bluetooth/le/ScanCallback;)V",&[a.r(1)]));
    n.class("Landroid/bluetooth/BluetoothDevice;");
    n.n("getType()I",|_,_|Ok(2));
    n.n("getBondState()I",|_,_|Ok(10));
    n.n("getName()Ljava/lang/String;",|vm,a|call(vm,"name","(Landroid/bluetooth/BluetoothDevice;)Ljava/lang/String;",&[a.r(0)]));
    for sig in ["connectGatt(Landroid/content/Context;ZLandroid/bluetooth/BluetoothGattCallback;)Landroid/bluetooth/BluetoothGatt;",
                "connectGatt(Landroid/content/Context;ZLandroid/bluetooth/BluetoothGattCallback;I)Landroid/bluetooth/BluetoothGatt;",
                "connectGatt(Landroid/content/Context;ZLandroid/bluetooth/BluetoothGattCallback;II)Landroid/bluetooth/BluetoothGatt;",
                "connectGatt(Landroid/content/Context;ZLandroid/bluetooth/BluetoothGattCallback;IILandroid/os/Handler;)Landroid/bluetooth/BluetoothGatt;"] {
        n.n(sig,|vm,a|call(vm,"connect","(Landroid/bluetooth/BluetoothDevice;Landroid/bluetooth/BluetoothGattCallback;)Landroid/bluetooth/BluetoothGatt;",&[a.r(0),a.r(3)]));
    }
    n.class("Landroid/bluetooth/BluetoothGatt;");
    macro_rules! bridge {
        ($method:literal,$target:literal,$sig:literal,$($arg:literal),*) => {
            n.n($method,|vm,a|call(vm,$target,concat!("(Landroid/bluetooth/BluetoothGatt;",$sig),&[a.r(0),$(a.u($arg)),*]));
        };
    }
    bridge!("getDevice","device",")Landroid/bluetooth/BluetoothDevice;",);
    bridge!("discoverServices","discover",")Z",);
    bridge!("getServices","services",")Ljava/util/List;",);
    bridge!("getService","service","Ljava/util/UUID;)Landroid/bluetooth/BluetoothGattService;",1);
    bridge!("disconnect","disconnect",")V",);
    bridge!("close","close",")V",);
    bridge!("readCharacteristic","read","Landroid/bluetooth/BluetoothGattCharacteristic;)Z",1);
    bridge!("writeCharacteristic","write","Landroid/bluetooth/BluetoothGattCharacteristic;)Z",1);
    bridge!("setCharacteristicNotification","notifyValue","Landroid/bluetooth/BluetoothGattCharacteristic;Z)Z",1,2);
    bridge!("writeDescriptor","descriptor","Landroid/bluetooth/BluetoothGattDescriptor;)Z",1);
    bridge!("requestMtu","mtu","I)Z",1);
}
#[no_mangle]
pub unsafe extern "C" fn td_device(h:*mut TdHandle, msg:*const c_char, data:*const u8, len:usize){
    let Some(td)=h.as_mut() else{return};
    if msg.is_null() || len>12*1024*1024 {return}
    let s=cstr_to_string(msg);
    if s=="on" || s=="off" { ON.set(s=="on"); }
    if s=="photo" {
        PHOTO.with(|p| *p.borrow_mut()=if data.is_null()||len==0 {vec![]} else {std::slice::from_raw_parts(data,len).to_vec()});
    }
    td.machine.tell(CLASS,"receive(Ljava/lang/String;)V",&s);
}
