#include <Arduino.h>
#include <SPI.h>
#include <RadioLib.h>
#include <TinyGPSPlus.h>

// ====== MODE SIMULATION ======
// 1 = position GPS simulée, 0 = vrai GPS NEO-7M
#define SIMULATE_GPS 1

// Centre de la zone de pâturage simulée (même zone que simulator.py)
const double CENTER_LAT = 36.9380;
const double CENTER_LON = 8.7560;

// GPS NEO-7M
#define GPS_RX_PIN 1
#define GPS_TX_PIN 2

// Identifiant de l'animal (un ID différent par carte)
#define ANIMAL_COUNT 4

const char* ANIMAL_IDS[ANIMAL_COUNT] = {
  "T001",
  "T002",
  "T003",
  "T005"
};

int currentAnimal = 0;

// Heltec WiFi LoRa 32 V3 - SX1262
#define LORA_NSS   8
#define LORA_DIO1  14
#define LORA_RST   12
#define LORA_BUSY  13
#define LORA_SCK   9
#define LORA_MISO  11
#define LORA_MOSI  10

// Paramètres radio : IDENTIQUES sur la passerelle
#define LORA_FREQ 868.0
#define LORA_BW   125.0
#define LORA_SF   7
#define LORA_CR   5
#define LORA_SYNC 0x12
#define LORA_PWR  10
#define LORA_PREAMBLE 8
#define LORA_TCXO 1.8   // si erreur à l'init, essaie 1.6

HardwareSerial GPSSerial(1);
TinyGPSPlus gps;
SX1262 radio = new Module(LORA_NSS, LORA_DIO1, LORA_RST, LORA_BUSY);

unsigned long lastSend = 0;
const unsigned long SEND_INTERVAL = 15000;

// ====== ÉTAT SIMULÉ ======
double simLat = CENTER_LAT;
double simLon = CENTER_LON;
float  simSpeed = 1.0;
float  simActivity = 0.3;
float  simBattery = 100.0;
String simMode = "normal";   // normal | escape | still | rush

float randRange(float a, float b) {
  return a + (b - a) * (esp_random() / 4294967295.0f);
}

// Approximation d'une loi normale (somme de 4 uniformes)
float randGauss(float sigma) {
  float s = 0;
  for (int i = 0; i < 4; i++) s += randRange(-1.0f, 1.0f);
  return (s / 2.0f) * sigma;
}

void simulateStep() {
  if (simMode == "escape") {
    simLat += 0.0004; simLon += 0.0004;
    simSpeed = 3.0; simActivity = 0.6;
  } else if (simMode == "still") {
    simSpeed = 0.0; simActivity = 0.01;
  } else if (simMode == "rush") {
    simLat += randRange(-0.0005, 0.0005);
    simLon += randRange(-0.0005, 0.0005);
    simSpeed = randRange(12, 18); simActivity = 0.95;
  } else {
    simLat += (CENTER_LAT - simLat) * 0.1 + randGauss(0.0002);
    simLon += (CENTER_LON - simLon) * 0.1 + randGauss(0.0002);
    simSpeed = fabs(1.0 + randGauss(0.5));
    simActivity = fminf(1.0f, fabsf(0.3f + randGauss(0.15f)));
  }
  simBattery = fmaxf(0.0f, simBattery - 0.01f);
}

// Commandes depuis le moniteur série : normal / escape / still / rush
void readSerialCommands() {
  while (Serial.available()) {
    String cmd = Serial.readStringUntil('\n');
    cmd.trim();
    if (cmd == "normal" || cmd == "escape" || cmd == "still" || cmd == "rush") {
      simMode = cmd;
      Serial.print("Mode simulation: ");
      Serial.println(simMode);
    }
  }
}

void setup() {
  Serial.begin(115200);
  delay(1500);
  Serial.println("\n=== EMETTEUR " ANIMAL_ID " ===");

#if SIMULATE_GPS
  Serial.println("MODE: GPS SIMULE (commandes: normal, escape, still, rush)");
#else
  GPSSerial.begin(9600, SERIAL_8N1, GPS_RX_PIN, GPS_TX_PIN);
  Serial.println("MODE: GPS REEL");
#endif

  SPI.begin(LORA_SCK, LORA_MISO, LORA_MOSI, LORA_NSS);
  radio.setDio2AsRfSwitch(true);

  int state = radio.begin(LORA_FREQ, LORA_BW, LORA_SF, LORA_CR,
                          LORA_SYNC, LORA_PWR, LORA_PREAMBLE, LORA_TCXO);
  if (state != RADIOLIB_ERR_NONE) {
    Serial.print("LoRa error: ");
    Serial.println(state);
    while (true) delay(1000);
  }
  Serial.println("LoRa READY");
}

void sendTelemetry() {
  double lat, lon;
  float speed, activity, battery;

#if SIMULATE_GPS
  simulateStep();
  lat = simLat; lon = simLon;
  speed = simSpeed; activity = simActivity; battery = simBattery;
#else
  if (!gps.location.isValid()) {
    Serial.println("Waiting for GPS fix...");
    return;
  }
  lat = gps.location.lat();
  lon = gps.location.lng();
  speed = gps.speed.isValid() ? gps.speed.kmph() : 0;
  activity = 0.3;    // à remplacer plus tard
  battery = 100.0;   // à remplacer plus tard
#endif

  // Pas de "ts" ici : c'est la passerelle qui l'ajoute
  char packet[160];
  snprintf(packet, sizeof(packet),
    "{\"tracker_id\":\"%s\",\"lat\":%.6f,\"lon\":%.6f,"
    "\"speed\":%.2f,\"activity\":%.2f,\"battery\":%d}",
   ANIMAL_IDS[currentAnimal], lat, lon, speed, activity, (int)battery);

  Serial.print("TX: ");
  Serial.println(packet);

  int state = radio.transmit((uint8_t*)packet, strlen(packet));
  if (state == RADIOLIB_ERR_NONE) {
    Serial.println("LoRa SENT OK");
  } else {
    Serial.print("LoRa TX ERROR: ");
    Serial.println(state);
  }
}

void loop() {
#if SIMULATE_GPS
  readSerialCommands();
#else
  while (GPSSerial.available()) gps.encode(GPSSerial.read());
#endif

  if (millis() - lastSend >= SEND_INTERVAL) {
    lastSend = millis();
    sendTelemetry();

#if SIMULATE_GPS
    currentAnimal++;

    if (currentAnimal >= ANIMAL_COUNT) {
        currentAnimal = 0;
    }
#endif
}
}