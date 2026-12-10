package com.SkrinVex.Burrow

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/** Принимает пуши FCM. Текста в них нет: только «есть новое в чате», зашифрованное. */
class BurrowMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) = PushBridge.onNewToken(token)

    override fun onMessageReceived(message: RemoteMessage) {
        if (PushBridge.foreground) return
        val p = PushBridge.decode(this, message.data) ?: return
        PushBridge.show(this, p)
    }
}
