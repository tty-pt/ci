#include <jni.h>
#include "axil_embed.h"

JNIEXPORT jint JNICALL
Java_pt_tty_axil_MainActivity_nativeStart(JNIEnv *env, jobject thiz,
					  jstring dataDir, jstring assetDir)
{
	(void)thiz;
	const char *d = (*env)->GetStringUTFChars(env, dataDir, NULL);
	const char *a = (*env)->GetStringUTFChars(env, assetDir, NULL);
	int port = app_start(d, a, 0);
	(*env)->ReleaseStringUTFChars(env, dataDir, d);
	(*env)->ReleaseStringUTFChars(env, assetDir, a);
	return (jint)port;
}

JNIEXPORT void JNICALL
Java_pt_tty_axil_MainActivity_nativeStop(JNIEnv *env, jobject thiz)
{
	(void)env;
	(void)thiz;
	app_stop();
}
