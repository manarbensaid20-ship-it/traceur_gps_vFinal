#include <Arduino.h>
#include <SPI.h>
#include <WiFi.h>
#include <time.h>
#include <RadioLib.h>
#include <PubSubClient.h>
#include <ArduinoJson.h>

// ====== À MODIFIER ======
const char* WIFI_SSID  = "Airbox-E6DA";
const char* WIFI_PASS  = "JVJVHr2U";
const char* MQTT_HOST  = " 192.168.1.103";   // IP de ton PC (commande: ipconfig), PAS localhost
const uint16_t MQTT_PORT = 1883;
const char* MQTT_TOPIC = "livestock/telemetry";

// Heltec WiFi LoRa 32 V3 - SX1262
#define LORA_NSS   8
#define LORA_DIO1  14
#define LORA_RST   12
#define LORA_BUSY  13
#define LORA_SCK   9
#define LORA_MISO  11
#define LORA_MOSI  10

// Paramètres radio : IDENTIQUES à l'émetteur
#define LORA_FREQ 868.0
#define LORA_BW   125.0
#define LORA_SF   7
#define LORA_CR   5
#define LORA_SYNC 0x12
#define LORA_PWR  10
#define LORA_PREAMBLE 8
#define LORA_TCXO 1.8

SX1262 radio = new Module(LORA_NSS, LORA_DIO1, LORA_RST, LORA_BUSY);
WiFiClient wifiClient;
PubSubClient mqtt(wifiClient);

volatile bool rxFlag = false;
void IRAM_ATTR onLoraRx() { rxFlag = true; }

unsigned long lastMqttTry = 0;

void connectWiFi() {
  Serial.print("WiFi ");
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  unsigned long t0 = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t0 < 20000) {
    delay(500);
    Serial.print(".");
  }
  if (WiFi.status() == WL_CONNECTED) {
    Serial.print(" OK, IP: ");
    Serial.println(WiFi.localIP());
  } else {
    Serial.println(" ECHEC");
  }
}

// Heure UTC via NTP (la passerelle n'a pas de GPS)
void syncTime() {
  configTime(0, 0, "pool.ntp.org", "time.google.com");
  Serial.print("NTP ");
  unsigned long t0 = millis();
  while (time(nullptr) < 1700000000 && millis() - t0 < 15000) {
    delay(500);
    Serial.print(".");
  }
  Serial.println(time(nullptr) >= 1700000000 ? " OK" : " ECHEC");
}

bool isoNow(char* out, size_t n) {
  time_t now = time(nullptr);
  if (now < 1700000000) return false;
  struct tm t;
  gmtime_r(&now, &t);
  strftime(out, n, "%Y-%m-%dT%H:%M:%SZ", &t);
  return true;
}

void ensureMqtt() {
  if (mqtt.connected()) return;
  if (millis() - lastMqttTry < 5000) return;
  lastMqttTry = millis();

  if (WiFi.status() != WL_CONNECTED) {
    connectWiFi();
    return;
  }
  Serial.print("MQTT connexion... ");
  String clientId = "lora-gateway-" + String((uint32_t)ESP.getEfuseMac(), HEX);
  if (mqtt.connect(clientId.c_str())) {
    Serial.println("OK");
  } else {
    Serial.print("echec, rc=");
    Serial.println(mqtt.state());
  }
}

void handlePacket(const String& raw) {
  JsonDocument doc;
  DeserializationError err = deserializeJson(doc, raw);
  if (err) {
    Serial.print("JSON invalide: ");
    Serial.println(err.c_str());
    return;
  }
  if (!doc["tracker_id"].is<const char*>() || !doc["lat"].is<double>() ||
      !doc["lon"].is<double>()) {
    Serial.println("Paquet incomplet, ignore");
    return;
  }

  char ts[25];
  if (!isoNow(ts, sizeof(ts))) {
    Serial.println("Heure non synchronisee, paquet ignore");
    return;
  }
  doc["ts"] = ts;

  char out[300];
  size_t len = serializeJson(doc, out, sizeof(out));

  if (!mqtt.connected()) {
    Serial.println("MQTT deconnecte, paquet perdu");
    return;
  }
  if (mqtt.publish(MQTT_TOPIC, (const uint8_t*)out, len)) {
    Serial.print("MQTT -> ");
    Serial.print(MQTT_TOPIC);
    Serial.print(" : ");
    Serial.println(out);
  } else {
    Serial.println("Echec publish MQTT");
  }
}

void setup() {
  Serial.begin(115200);
  delay(1500);
  Serial.println("\n=== PASSERELLE LoRa -> MQTT ===");

  connectWiFi();
  syncTime();

  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setBufferSize(512);

  SPI.begin(LORA_SCK, LORA_MISO, LORA_MOSI, LORA_NSS);
  radio.setDio2AsRfSwitch(true);

  int state = radio.begin(LORA_FREQ, LORA_BW, LORA_SF, LORA_CR,
                          LORA_SYNC, LORA_PWR, LORA_PREAMBLE, LORA_TCXO);
  if (state != RADIOLIB_ERR_NONE) {
    Serial.print("LoRa error: ");
    Serial.println(state);
    while (true) delay(1000);
  }
  radio.setDio1Action(onLoraRx);
  radio.startReceive();
  Serial.println("LoRa RX READY");
}

void loop() {
  ensureMqtt();
  mqtt.loop();

  if (rxFlag) {
    rxFlag = false;
    String msg;
    int state = radio.readData(msg);
    if (state == RADIOLIB_ERR_NONE) {
      Serial.print("\nLoRa RX (RSSI ");
      Serial.print(radio.getRSSI());
      Serial.print(" dBm, SNR ");
      Serial.print(radio.getSNR());
      Serial.print(" dB): ");
      Serial.println(msg);
      handlePacket(msg);
    } else {
      Serial.print("LoRa RX error: ");
      Serial.println(state);
    }
    radio.startReceive();
  }
}