// WDM / PortCls Adapter entry point for Audio Device Duplicator Virtual Audio Cable.

#include <ntddk.h>
#include <portcls.h>
#include "ringbuffer.h"

extern "C" NTSTATUS AddDevice(
    _In_ PDRIVER_OBJECT DriverObject,
    _In_ PDEVICE_OBJECT PhysicalDeviceObject
) {
    UNREFERENCED_PARAMETER(DriverObject);
    UNREFERENCED_PARAMETER(PhysicalDeviceObject);
    return STATUS_SUCCESS;
}

extern "C" NTSTATUS DriverEntry(
    _In_ PDRIVER_OBJECT DriverObject,
    _In_ PUNICODE_STRING RegistryPath
) {
    UNREFERENCED_PARAMETER(RegistryPath);
    AddCable::gSharedCableRing.Initialize();
    return PcInitializeAdapterDriver(
        DriverObject,
        RegistryPath,
        reinterpret_cast<PADDDEVICE>(&AddDevice)
    );
}
