package com.gridmakers.biogrid;

import android.os.Bundle;
import androidx.activity.EdgeToEdge;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        // Before super.onCreate, which builds the bridge (ADR-0007, ADR-0008).
        registerPlugin(ShiftLocationPlugin.class);
        registerPlugin(OfferPushPlugin.class);
        super.onCreate(savedInstanceState);
        EdgeToEdge.enable(this);
    }

    @Override
    public void onStart() {
        super.onStart();
        // On screen the offer rings by itself, however the app was opened.
        OfferNotifications.appVisible = true;
        OfferNotifications.removeAll(this);
    }

    @Override
    public void onStop() {
        OfferNotifications.appVisible = false;
        super.onStop();
    }
}
