// Improved version of SmartMoneyWatchdog.mq5

// Validation gate for debugging
#define DEBUG

input double threshold = 100.0;     // Threshold for alerts
input double balance = 0.0;          // Account balance

void OnStart() {
   ValidateInputs();
   AlertLogic();
}

// Function to validate inputs
void ValidateInputs() {
   #ifdef DEBUG
   Print("Validating inputs...");
   #endif
   if (threshold <= 0) {
       Print("Error: Threshold must be positive!");
       return;
   }
   if (balance < 0) {
       Print("Error: Balance cannot be negative!");
       return;
   }
}

// Corrected alert logic
void AlertLogic() {
   #ifdef DEBUG
   Print("Running alert logic...");
   #endif
   if (balance < threshold) {
       Print("Alert: Balance is below the threshold!");
   } else {
       Print("Balance is within acceptable limits.");
   }
}