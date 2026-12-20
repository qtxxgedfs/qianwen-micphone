using System;
using System.Runtime.InteropServices;

// Core Audio property-store helper for PKEY_AudioEndpoint_Disable_SysFx
// on the current default capture endpoint. This is the same property changed
// by the Windows "Audio enhancements" microphone setting.
public static class MicFxInterop
{
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice
    {
        int Activate(ref Guid iid, uint clsCtx, IntPtr activationParams, out IntPtr iface);
        int OpenPropertyStore(int access, out IPropertyStore properties);
        int GetId(out IntPtr id);
        int GetState(out int state);
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPropertyStore
    {
        int GetCount(out uint count);
        int GetAt(uint index, out PROPERTYKEY key);
        int GetValue(ref PROPERTYKEY key, out PROPVARIANT value);
        int SetValue(ref PROPERTYKEY key, ref PROPVARIANT value);
        int Commit();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROPERTYKEY
    {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    private struct PROPVARIANT
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public uint ulVal;
    }

    private const int STGM_READ = 0;
    private const int STGM_READWRITE = 2;
    private const int E_CAPTURE = 1;
    private const int E_CONSOLE = 0;
    private const ushort VT_UI4 = 19;
    private const uint DisableSysFxPid = 5;
    private static readonly Guid DisableSysFxFmtid = new Guid("1da5d803-d492-4edd-8c23-e0c0ffee7f0e");
    private static readonly Guid MMDeviceEnumeratorClsid = new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E");

    private static void Check(int hr, string operation)
    {
        if (hr != 0)
        {
            throw new COMException(operation + " failed, HRESULT=0x" + hr.ToString("X8"), hr);
        }
    }

    private static IPropertyStore OpenDefaultCaptureStore(int access)
    {
        object comObject = Activator.CreateInstance(Type.GetTypeFromCLSID(MMDeviceEnumeratorClsid));
        var enumerator = (IMMDeviceEnumerator)comObject;
        IMMDevice device;
        Check(enumerator.GetDefaultAudioEndpoint(E_CAPTURE, E_CONSOLE, out device), "GetDefaultAudioEndpoint");
        IPropertyStore store;
        Check(device.OpenPropertyStore(access, out store), "OpenPropertyStore");
        return store;
    }

    // Returns e.g. "present, value=0", "present, value=1", or "not set (defaults to enabled)".
    public static string GetDisableSysFx()
    {
        IPropertyStore store = OpenDefaultCaptureStore(STGM_READ);
        var key = new PROPERTYKEY { fmtid = DisableSysFxFmtid, pid = DisableSysFxPid };
        PROPVARIANT value;
        Check(store.GetValue(ref key, out value), "GetValue");
        if (value.vt == 0)
        {
            return "not set (defaults to enabled)";
        }
        if (value.vt == VT_UI4)
        {
            return "present, value=" + value.ulVal;
        }
        return "present, unexpected VT=" + value.vt;
    }

    // Sets PKEY_AudioEndpoint_Disable_SysFx for the default capture endpoint.
    // Pass 1 to disable system audio effects, or 0 to enable them again.
    public static string SetDisableSysFx(uint value)
    {
        IPropertyStore store = OpenDefaultCaptureStore(STGM_READWRITE);
        var key = new PROPERTYKEY { fmtid = DisableSysFxFmtid, pid = DisableSysFxPid };
        var prop = new PROPVARIANT();
        prop.vt = VT_UI4;
        prop.ulVal = value;
        Check(store.SetValue(ref key, ref prop), "SetValue");
        Check(store.Commit(), "Commit");
        return GetDisableSysFx();
    }
}
