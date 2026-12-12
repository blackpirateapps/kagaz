# jnidispatch looks up these JNA types and their members by name.
-keep class !com.sun.jna.Native,!com.sun.jna.Native$AWT,com.sun.jna.** { *; }

# Keep the methods that initIDs resolves directly. Unused desktop window APIs can shrink.
-keep class com.sun.jna.Native {
    static void dispose();
    static com.sun.jna.NativeMapped fromNative(java.lang.Class, java.lang.Object);
    static com.sun.jna.NativeMapped fromNative(java.lang.reflect.Method, java.lang.Object);
    static java.lang.Class nativeType(java.lang.Class);
    static java.lang.Object toNative(com.sun.jna.ToNativeConverter, java.lang.Object);
    static java.lang.Object fromNative(com.sun.jna.FromNativeConverter, java.lang.Object, java.lang.reflect.Method);
}
-keepclassmembers,allowshrinking class com.sun.jna.Native {
    native <methods>;
}
