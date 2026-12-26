# R8 rules for the release build (R8-BALFOUR-2026-11-12, healer:8ab059db; same rules as Randalls Rewards healer:cc015830).
# Capacitor (@capacitor/android) and its plugins ship consumer rules that keep every Plugin subclass
# and its @PluginMethod/@PermissionCallback/@ActivityCallback methods by name: the bridge looks them up
# reflectively from capacitor.plugins.json. Manifest components (MainActivity and any messaging service)
# are kept by AAPT's generated rules. Only what those cannot know about is here.

# Methods called from JavaScript by name (LoyaltyShell and CardPage bridges).
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keepattributes JavascriptInterface

# Readable Play crash reports: Play applies the mapping.txt inside the AAB; keep line numbers for it
# and hide the source file names.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# R8-CAPACITOR-ANNOTATIONS-2026-12-27 (healer:5066bf3d): the rules Capacitor ships from 8.6.x, missing from the 8.5.2 used here.
# The annotation types are read by reflection; unkept, R8 turns the annotation cached in PluginHandle into null
# ("missing @CapacitorPlugin annotation for plugin PushNotifications"), so every permission check fails quietly and a
# member's push token is never registered again. release-android.sh refuses a build whose mapping renames them.
-keep @interface com.getcapacitor.annotation.** { *; }
-keep @interface com.getcapacitor.PluginMethod { *; }
-keep @interface com.getcapacitor.NativePlugin { *; }
-keepclassmembers class * extends com.getcapacitor.Plugin {
    @com.getcapacitor.annotation.ActivityCallback <methods>;
    @com.getcapacitor.annotation.PermissionCallback <methods>;
}
