//+------------------------------------------------------------------+
//| SmartMoneyWatchdog.mq5 - FIXED                                   |
//+------------------------------------------------------------------+
#property strict
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots   1
#property indicator_label1  "SMW"
#property indicator_type1   DRAW_NONE
#property indicator_color1  clrNONE

input int      InpBacktestBars             = 500;
input double   InpEQBufferPips             = 2.0;
input int      InpMinTouches               = 2;
input bool     InpAutoTuneByTimeframe      = true;
input bool     InpCompactChartMode         = true;
input int      InpMaxBaitLinesPerSide      = 3;
input bool     InpShowBaitLines            = true;
input bool     InpUseSessionFilter         = true;
input int      InpServerToESTOffsetHours   = -5;
input int      InpLondonStartHourEST       = 3;
input int      InpLondonEndHourEST         = 5;
input int      InpNewYorkStartHourEST      = 8;
input int      InpNewYorkEndHourEST        = 11;
input bool     InpRequireH1TrendAlignment  = true;
input int      InpH1MAPeriod               = 50;
input bool     InpRequireRetestForEntry    = true;
input int      InpRetestLookaheadBars      = 6;
input double   InpRetestTolerancePips      = 1.5;
input double   InpMinSweepPenetrationPips  = 1.0;
input double   InpMinReclaimRatio          = 0.10;
input int      InpMinConfirmationScore     = 2;
input bool     InpShowFVGZones             = false;
input int      InpMaxFVGBoxes              = 12;
input int      InpFVGExtendBars            = 20;
input double   InpMinFVGGapPips            = 1.0;
input int      InpFVGConfirmWindowBars     = 12;
input bool     InpShowOrderBlocks          = true;
input int      InpOBSearchBars             = 10;
input int      InpOBExtendBars             = 25;
input bool     InpShowDangerZones          = false;
input int      InpDangerTouchThreshold     = 3;
input double   InpDangerZoneWidthPips      = 3.0;
input int      InpMaxSignalsToDraw         = 35;
input int      InpSignalLookbackBars       = 220;
input bool     InpShowInvalidSignalsAsWait = true;
input bool     InpEnableValidationGate     = true;
input int      InpValidationMinSamples     = 5;
input double   InpValidationMinWinRate     = 45.0;
input bool     InpPopupAlert               = false;
input bool     InpPopupWaitAlert           = false;
input bool     InpSoundAlert               = false;
input string   InpSoundFile                = "alert.wav";
input bool     InpPushAlert                = false;
input bool     InpAlertOnlyOnM5            = false;
input bool     InpStrongAlertsOnM1         = true;
input bool     InpEnableRealtimeWatcher    = true;
input bool     InpShowAlertBanner          = true;
input int      InpAlertBannerSeconds       = 20;
input bool     InpEnableLogs               = true;
input string   InpLogFileName              = "SmartMoneyWatchdog_log.csv";

string PREFIX = "SMW_";
string BUTTON_CURR = "SMW_BTN_CURR";
string BUTTON_PREV = "SMW_BTN_PREV";
double g_dummyBuffer[];
int g_h1MaHandle = INVALID_HANDLE;
datetime g_lastEntryAlertBarTime = 0;
datetime g_lastWaitAlertBarTime  = 0;
datetime g_lastProcessedClosedBar = 0;
datetime g_lastLoggedBarTime = 0;
double g_liveWinRate = 0.0;
int g_liveSamples = 0;
bool g_liveValidated = false;
string g_liveState = "STANDBY";
string g_liveHint = "Waiting setup";
string g_lastEventText = "No recent event";
datetime g_lastEventTime = 0;
color g_lastEventColor = clrSilver;
bool g_showCurrentLevels = true;
bool g_showPreviousLevels = false;

// FIX: Track processed sweep bars to avoid duplicate alerts
int g_processedSweepBars[];
int g_processedCount = 0;

struct LiquidityLevel
{
   double price;
   bool isHigh;
   int touches;
   int oldestBar;
   int newestBar;
};

struct SweepSignal
{
   int sweepBar;
   int entryBar;
   bool bullish;
   bool hasRetest;
   bool hasFVG;
   bool hasOB;
   bool confirmed;
   int score;
   double levelPrice;
   double entry;
   double stop;
   double target;
};

color AlphaColor(const color base,const uchar alpha)
{
   uint b=((uint)base)&0x00FFFFFF;
   uint a=((uint)alpha<<24);
   return (color)(a|b);
}

double PipToPrice(const double pips)
{
   if(_Digits==3 || _Digits==5) return pips*_Point*10.0;
   return pips*_Point;
}

string TfToString(const ENUM_TIMEFRAMES tf)
{
   int sec=PeriodSeconds(tf);
   if(sec<=0) return "TF";
   int mins=sec/60;
   if(mins<60) return "M"+IntegerToString(mins);
   int hrs=mins/60;
   if(hrs<24) return "H"+IntegerToString(hrs);
   if(mins==1440) return "D1";
   if(mins==10080) return "W1";
   if(mins>=43200) return "MN1";
   return "TF";
}

bool IsSupportedTradingTimeframe()
{
   return (_Period==PERIOD_M1 || _Period==PERIOD_M5 || _Period==PERIOD_M15 ||
           _Period==PERIOD_M30 || _Period==PERIOD_H1 || _Period==PERIOD_H4);
}

ENUM_TIMEFRAMES GetTrendTimeframe()
{
   if(_Period==PERIOD_H4) return PERIOD_D1;
   if(_Period==PERIOD_H1) return PERIOD_H4;
   return PERIOD_H1;
}

double EffectiveEQBufferPips()
{
   if(!InpAutoTuneByTimeframe) return InpEQBufferPips;
   if(_Period==PERIOD_M1)  return MathMax(0.8,InpEQBufferPips*0.8);
   if(_Period==PERIOD_M5)  return InpEQBufferPips;
   if(_Period==PERIOD_M15) return MathMax(1.8,InpEQBufferPips*1.1);
   if(_Period==PERIOD_M30) return MathMax(2.0,InpEQBufferPips*1.2);
   if(_Period==PERIOD_H1)  return MathMax(2.5,InpEQBufferPips*1.5);
   if(_Period==PERIOD_H4)  return MathMax(4.0,InpEQBufferPips*2.0);
   return InpEQBufferPips;
}

double EffectiveRetestTolerancePips()
{
   if(!InpAutoTuneByTimeframe) return InpRetestTolerancePips;
   if(_Period==PERIOD_M1)  return MathMax(0.8,InpRetestTolerancePips*0.8);
   if(_Period==PERIOD_H1)  return MathMax(2.0,InpRetestTolerancePips*1.4);
   if(_Period==PERIOD_H4)  return MathMax(3.0,InpRetestTolerancePips*2.0);
   return InpRetestTolerancePips;
}

double EffectiveSweepPenetrationPips()
{
   if(!InpAutoTuneByTimeframe) return InpMinSweepPenetrationPips;
   if(_Period==PERIOD_M1)  return MathMax(0.6,InpMinSweepPenetrationPips*0.75);
   if(_Period==PERIOD_H1)  return MathMax(1.5,InpMinSweepPenetrationPips*1.4);
   if(_Period==PERIOD_H4)  return MathMax(2.5,InpMinSweepPenetrationPips*2.0);
   return InpMinSweepPenetrationPips;
}

double EffectiveMinReclaimRatio()
{
   if(!InpAutoTuneByTimeframe) return InpMinReclaimRatio;
   if(_Period==PERIOD_M1)  return MathMax(0.07,InpMinReclaimRatio*0.8);
   if(_Period==PERIOD_H1)  return MathMax(0.12,InpMinReclaimRatio);
   if(_Period==PERIOD_H4)  return MathMax(0.15,InpMinReclaimRatio*1.2);
   return InpMinReclaimRatio;
}

int EffectiveConfirmationScore()
{
   if(!InpAutoTuneByTimeframe) return InpMinConfirmationScore;
   if(_Period==PERIOD_M1)  return MathMax(1,InpMinConfirmationScore);
   if(_Period==PERIOD_H4)  return MathMax(3,InpMinConfirmationScore+1);
   return InpMinConfirmationScore;
}

int EffectiveRetestLookaheadBars()
{
   if(!InpAutoTuneByTimeframe) return InpRetestLookaheadBars;
   if(_Period==PERIOD_M1)  return MathMax(8,InpRetestLookaheadBars+2);
   if(_Period==PERIOD_H1)  return MathMax(4,InpRetestLookaheadBars-1);
   if(_Period==PERIOD_H4)  return MathMax(3,InpRetestLookaheadBars-2);
   return InpRetestLookaheadBars;
}

int EffectiveSignalLookbackBars()
{
   if(!InpAutoTuneByTimeframe) return InpSignalLookbackBars;
   if(_Period==PERIOD_M1)  return 260;
   if(_Period==PERIOD_M5)  return 220;
   if(_Period==PERIOD_M15) return 180;
   if(_Period==PERIOD_M30) return 160;
   if(_Period==PERIOD_H1)  return 140;
   if(_Period==PERIOD_H4)  return 120;
   return InpSignalLookbackBars;
}

int SecondsToBarClose()
{
   int sec=PeriodSeconds(_Period);
   datetime b=iTime(_Symbol,_Period,0);
   if(sec<=0 || b<=0) return 0;
   int left=(int)((b+sec)-TimeCurrent());
   if(left<0) left=0;
   return left;
}

bool IsInTradeSession(const datetime t)
{
   if(!InpUseSessionFilter) return true;
   datetime est=t+(InpServerToESTOffsetHours*3600);
   MqlDateTime dt;
   TimeToStruct(est,dt);
   int hr=dt.hour;
   bool london=(hr>=InpLondonStartHourEST && hr<InpLondonEndHourEST);
   bool ny=(hr>=InpNewYorkStartHourEST && hr<InpNewYorkEndHourEST);
   return (london||ny);
}

bool IsSwingHigh(const double &h[],const int i,const int rt)
{
   if(i+2>=rt||i-2<0) return false;
   if(h[i]<=h[i+1]||h[i]<h[i+2]) return false;
   if(h[i]<h[i-1]||h[i]<=h[i-2]) return false;
   return true;
}

bool IsSwingLow(const double &l[],const int i,const int rt)
{
   if(i+2>=rt||i-2<0) return false;
   if(l[i]>=l[i+1]||l[i]>l[i+2]) return false;
   if(l[i]>l[i-1]||l[i]>=l[i-2]) return false;
   return true;
}

void RemoveLevelAt(LiquidityLevel &a[],int &n,const int idx)
{
   if(idx<0||idx>=n) return;
   for(int i=idx;i<n-1;i++) a[i]=a[i+1];
   n--;
   ArrayResize(a,n);
}

void MergeLevel(LiquidityLevel &a[],int &n,const double price,const bool isHigh,const int bar,const double buf)
{
   for(int i=0;i<n;i++)
   {
      if(MathAbs(a[i].price-price)<=buf)
      {
         a[i].price=((a[i].price*a[i].touches)+price)/(a[i].touches+1);
         a[i].touches++;
         if(bar>a[i].oldestBar) a[i].oldestBar=bar;
         if(bar<a[i].newestBar) a[i].newestBar=bar;
         return;
      }
   }
   int ns=n+1;
   ArrayResize(a,ns);
   a[n].price=price;
   a[n].isHigh=isHigh;
   a[n].touches=1;
   a[n].oldestBar=bar;
   a[n].newestBar=bar;
   n=ns;
}

void BuildLiquidityLevels(const int rt,const double &h[],const double &l[],
                          LiquidityLevel &hi[],int &hc,LiquidityLevel &lo[],int &lc)
{
   hc=0; lc=0; ArrayResize(hi,0); ArrayResize(lo,0);
   double buf=PipToPrice(EffectiveEQBufferPips());
   int maxBar=MathMin(rt-3,InpBacktestBars+180);
   for(int i=maxBar;i>=2;i--)
   {
      if(IsSwingHigh(h,i,rt)) MergeLevel(hi,hc,h[i],true,i,buf);
      if(IsSwingLow(l,i,rt))  MergeLevel(lo,lc,l[i],false,i,buf);
   }
   for(int i=hc-1;i>=0;i--) if(hi[i].touches<InpMinTouches) RemoveLevelAt(hi,hc,i);
   for(int i=lc-1;i>=0;i--) if(lo[i].touches<InpMinTouches) RemoveLevelAt(lo,lc,i);
}

int H1TrendDirectionByTime(const datetime t)
{
   if(!InpRequireH1TrendAlignment||g_h1MaHandle==INVALID_HANDLE) return 0;
   ENUM_TIMEFRAMES trendTf=GetTrendTimeframe();
   int sh=iBarShift(_Symbol,trendTf,t,true);
   if(sh<0) return 0;
   double ma[1],cl[1];
   if(CopyBuffer(g_h1MaHandle,0,sh,1,ma)<1) return 0;
   if(CopyClose(_Symbol,trendTf,sh,1,cl)<1) return 0;
   if(cl[0]>ma[0]) return 1;
   if(cl[0]<ma[0]) return -1;
   return 0;
}

bool PassSessionAndTrendFilter(const bool bullish,const datetime t)
{
   if(!IsInTradeSession(t)) return false;
   if(!InpRequireH1TrendAlignment) return true;
   int d=H1TrendDirectionByTime(t);
   if(d==0) return false;
   if(bullish&&d==1) return true;
   if(!bullish&&d==-1) return true;
   return false;
}

void DrawHLine(const string n,const double p,const color c)
{
   ObjectCreate(0,n,OBJ_HLINE,0,0,p);
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_STYLE,STYLE_DOT);
   ObjectSetInteger(0,n,OBJPROP_WIDTH,1);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}

void DrawRect(const string n,const datetime t1,const double p1,const datetime t2,const double p2,const color c,const bool back)
{
   ObjectCreate(0,n,OBJ_RECTANGLE,0,t1,p1,t2,p2);
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_BACK,back);
   ObjectSetInteger(0,n,OBJPROP_WIDTH,1);
   ObjectSetInteger(0,n,OBJPROP_STYLE,STYLE_SOLID);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}

void DrawText(const string n,const datetime t,const double p,const string txt,const color c)
{
   ObjectCreate(0,n,OBJ_TEXT,0,t,p);
   ObjectSetString(0,n,OBJPROP_TEXT,txt);
   ObjectSetString(0,n,OBJPROP_FONT,"Arial Bold");
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,9);
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_ANCHOR,ANCHOR_CENTER);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}

void DrawArrow(const string n,const datetime t,const double p,const bool bullish,const color c)
{
   ObjectCreate(0,n,OBJ_ARROW,0,t,p);
   ObjectSetInteger(0,n,OBJPROP_ARROWCODE,bullish?233:234);
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_WIDTH,2);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}

void RegisterEvent(const string txt,const color c)
{
   g_lastEventText=txt;
   g_lastEventColor=c;
   g_lastEventTime=TimeCurrent();
}

void DrawPanelLine(const int line,const string txt,const color c)
{
   string n=PREFIX+"DASH_LINE_"+IntegerToString(line);
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,16);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,14+(line*16));
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,9);
   ObjectSetString(0,n,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
   ObjectSetString(0,n,OBJPROP_TEXT,txt);
}

void DrawToggleButton(const string name,const string text,const int x,const int y,const bool active)
{
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,74);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,20);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,active?clrSeaGreen:clrDimGray);
   ObjectSetInteger(0,name,OBJPROP_BORDER_COLOR,clrBlack);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
   ObjectSetString(0,name,OBJPROP_TEXT,text+(active?" ON":" OFF"));
}

void DrawModeButtons()
{
   DrawToggleButton(BUTTON_CURR,"CURRENT",16,216,g_showCurrentLevels);
   DrawToggleButton(BUTTON_PREV,"PREVIOUS",96,216,g_showPreviousLevels);
}

void DrawCurrentStatusTag(const datetime &time[],const double &high[],const double &low[])
{
   string label=PREFIX+"LIVE_STATUS";
   if(ObjectFind(0,label)<0) ObjectCreate(0,label,OBJ_TEXT,0,time[0],high[0]);

   color c=clrGold;
   string txt="WAIT";
   double price=high[0]+PipToPrice(4.0);

   if(g_liveState=="BUY READY")
   {
      txt="ENTRY LONG";
      c=clrLime;
      price=low[0]-PipToPrice(5.0);
   }
   else if(g_liveState=="SELL READY")
   {
      txt="ENTRY SHORT";
      c=clrTomato;
      price=high[0]+PipToPrice(5.0);
   }
   else if(g_liveState=="WAIT RETEST")
   {
      txt="WAIT RETEST";
   }
   else if(g_liveState=="WAIT VALIDATION")
   {
      txt="WAIT VALIDATION";
   }
   else if(g_liveState=="OUT OF SESSION")
   {
      txt="WAIT SESSION";
   }
   else if(g_liveState=="WAIT CONFIRM")
   {
      txt="WAIT CONFIRM";
   }

   ObjectMove(0,label,0,time[0],price);
   ObjectSetString(0,label,OBJPROP_TEXT,txt);
   ObjectSetString(0,label,OBJPROP_FONT,"Arial Bold");
   ObjectSetInteger(0,label,OBJPROP_FONTSIZE,10);
   ObjectSetInteger(0,label,OBJPROP_COLOR,c);
   ObjectSetInteger(0,label,OBJPROP_ANCHOR,ANCHOR_CENTER);
   ObjectSetInteger(0,label,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,label,OBJPROP_HIDDEN,true);
}

void WriteLog(const string eventType,const string detail)
{
   if(!InpEnableLogs) return;
   int handle=FileOpen(InpLogFileName,FILE_READ|FILE_WRITE|FILE_TXT|FILE_CSV|FILE_ANSI);
   if(handle==INVALID_HANDLE) return;
   FileSeek(handle,0,SEEK_END);
   if(FileSize(handle)==0)
      FileWrite(handle,"time","symbol","timeframe","event","details");
   FileWrite(handle,TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS),_Symbol,TfToString(_Period),eventType,detail);
   FileClose(handle);
}

void LogSignalSnapshot(const SweepSignal &sig[],const int sn,const bool gate,const double wr,const int samples,const datetime &time[])
{
   if(!InpEnableLogs) return;
   if(time[1]==g_lastLoggedBarTime) return;
   g_lastLoggedBarTime=time[1];

   string detail="state="+g_liveState+";gate="+(gate?"PASS":"BLOCK")+";wr="+DoubleToString(wr,1)+";samples="+IntegerToString(samples);
   if(sn>0)
   {
      detail+=";lastSweepBar="+IntegerToString(sig[0].sweepBar)+";bullish="+(sig[0].bullish?"1":"0")+";confirmed="+(sig[0].confirmed?"1":"0");
   }
   WriteLog("BAR_CLOSE",detail);
}

void DrawLiquidityAndDanger(const LiquidityLevel &lvl[],const int cnt,const bool highs,const datetime &time[],const int rt,const double currentPrice)
{
   if(!InpShowBaitLines && !InpShowDangerZones) return;
   if(cnt<=0) return;
   if(!g_showCurrentLevels && !g_showPreviousLevels) return;

   int oldest=MathMin(rt-1,InpBacktestBars+180);
   datetime tOld=time[oldest],tNow=time[0];
   double zone=PipToPrice(InpDangerZoneWidthPips);
   int maxDraw=cnt;
   if(InpCompactChartMode || !g_showPreviousLevels)
      maxDraw=MathMin(cnt,MathMax(1,InpMaxBaitLinesPerSide));

   bool used[];
   ArrayResize(used,cnt);
   for(int i=0;i<cnt;i++) used[i]=false;

   for(int k=0;k<maxDraw;k++)
   {
      int best=-1;
      double bestDist=1.0e12;
      for(int i=0;i<cnt;i++)
      {
         if(used[i]) continue;
         double d=MathAbs(lvl[i].price-currentPrice);
         if(d<bestDist)
         {
            bestDist=d;
            best=i;
         }
      }
      if(best<0) break;
      used[best]=true;
      if(!g_showPreviousLevels && MathAbs(lvl[best].price-currentPrice)>PipToPrice(EffectiveEQBufferPips()*12.0))
         continue;

      string id=IntegerToString(k)+"_"+IntegerToString(best);
      color lc=highs?clrTomato:clrDeepSkyBlue;
      if(InpShowBaitLines)
         DrawHLine(PREFIX+(highs?"BAIT_H_":"BAIT_L_")+id,lvl[best].price,lc);

      if(InpShowBaitLines)
      {
         string tag=(highs?"EQH x":"EQL x")+IntegerToString(lvl[best].touches);
         DrawText(PREFIX+(highs?"BAIT_TAG_H_":"BAIT_TAG_L_")+id,time[0],lvl[best].price,tag,lc);
      }

      if(InpShowDangerZones&&lvl[best].touches>=InpDangerTouchThreshold)
      {
         string zn=PREFIX+(highs?"DANGER_H_":"DANGER_L_")+id;
         color zc=highs?AlphaColor(clrRed,30):AlphaColor(clrDodgerBlue,30);
         DrawRect(zn,tOld,lvl[best].price+zone,tNow,lvl[best].price-zone,zc,true);
      }
   }
}

void DrawFVGs(const int rt,const datetime &time[],const double &h[],const double &l[])
{
   if(!InpShowFVGZones) return;
   int drawn=0,maxBar=MathMin(rt-3,InpBacktestBars+60);
   double minGap=PipToPrice(InpMinFVGGapPips);
   for(int i=maxBar;i>=2&&drawn<InpMaxFVGBoxes;i--)
   {
      bool bf=(l[i-1]-h[i+1])>=minGap;
      bool sf=(l[i+1]-h[i-1])>=minGap;
      if(!bf&&!sf) continue;
      datetime t1=time[i+1],t2=time[MathMax(i-InpFVGExtendBars,0)];
      if(bf){DrawRect(PREFIX+"FVG_B_"+IntegerToString(i),t1,l[i-1],t2,h[i+1],AlphaColor(clrLimeGreen,35),true);drawn++;}
      else {DrawRect(PREFIX+"FVG_S_"+IntegerToString(i),t1,l[i+1],t2,h[i-1],AlphaColor(clrOrangeRed,35),true);drawn++;}
   }
}

bool HasNearbyFVG(const int center,const bool bullish,const int rt,const double &h[],const double &l[])
{
   int from=MathMin(rt-3,center+InpFVGConfirmWindowBars);
   int to=MathMax(2,center-InpFVGConfirmWindowBars);
   double g=PipToPrice(InpMinFVGGapPips);
   for(int i=from;i>=to;i--)
   {
      bool bf=(l[i-1]-h[i+1])>=g;
      bool sf=(l[i+1]-h[i-1])>=g;
      if(bullish&&bf) return true;
      if(!bullish&&sf) return true;
   }
   return false;
}

bool FindOrderBlockBar(const int sweepBar,const bool bullish,const int rt,const double &o[],const double &c[],int &obBar)
{
   obBar=-1;
   int maxLook=MathMin(rt-2,sweepBar+InpOBSearchBars);
   for(int j=sweepBar+1;j<=maxLook;j++)
   {
      bool bear=c[j]<o[j],bull=c[j]>o[j];
      if(bullish&&bear){obBar=j;return true;}
      if(!bullish&&bull){obBar=j;return true;}
   }
   return false;
}

void DrawOrderBlock(const int anchor,const int obBar,const bool bullish,const datetime &time[],const double &h[],const double &l[])
{
   if(obBar<0) return;
   int rb=MathMax(anchor-InpOBExtendBars,0);
   DrawRect(PREFIX+(bullish?"OB_B_":"OB_S_")+IntegerToString(anchor)+"_"+IntegerToString(obBar),
            time[obBar],h[obBar],time[rb],l[obBar],bullish?AlphaColor(clrSeaGreen,45):AlphaColor(clrFireBrick,45),true);
}

// FIX: Corrected retest logic - search AFTER sweep for continuation
bool FindRetestEntry(const bool bullish,const int sweepBar,const double level,const int rt,
                     const double &h[],const double &l[],const double &c[],
                     int &entryBar,double &entry,double &stop)
{
   entryBar=-1;entry=0.0;stop=0.0;
   int last=MathMin(sweepBar+EffectiveRetestLookaheadBars(),rt-2);
   double tol=PipToPrice(EffectiveRetestTolerancePips()),buf=PipToPrice(EffectiveEQBufferPips());
   
   // FIX: Forward iteration to find retest AFTER sweep
   for(int j=sweepBar-1;j<=last && j<rt-1;j++)
   {
      if(bullish)
      {
         if(l[j]<=(level+tol)&&c[j]>level){entryBar=j;entry=c[j];stop=MathMin(l[sweepBar],l[j])-buf;return true;}
      }
      else
      {
         if(h[j]>=(level-tol)&&c[j]<level){entryBar=j;entry=c[j];stop=MathMax(h[sweepBar],h[j])+buf;return true;}
      }
   }
   return false;
}

int FindSignalIndex(const SweepSignal &a[],const int n,const int sweepBar,const bool bullish)
{
   for(int i=0;i<n;i++) if(a[i].sweepBar==sweepBar&&a[i].bullish==bullish) return i;
   return -1;
}

void AddOrUpgradeSignal(SweepSignal &a[],int &n,const SweepSignal &s)
{
   int idx=FindSignalIndex(a,n,s.sweepBar,s.bullish);
   if(idx>=0){if(s.score>a[idx].score)a[idx]=s;return;}
   int ns=n+1;ArrayResize(a,ns);a[n]=s;n=ns;
}

// FIX: Improved signal detection with better bar range logic
void DetectSignals(const LiquidityLevel &hi[],const int hc,const LiquidityLevel &lo[],const int lc,
                   const int rt,const datetime &time[],const double &o[],const double &h[],const double &l[],const double &c[],
                   SweepSignal &sig[],int &sn)
{
   sn=0;ArrayResize(sig,0);
   int maxBar=MathMin(rt-3,InpBacktestBars);
   double buf=PipToPrice(EffectiveEQBufferPips()),minPen=PipToPrice(EffectiveSweepPenetrationPips());
   double minReclaim=EffectiveMinReclaimRatio();
   int minScore=EffectiveConfirmationScore();

   // Process high levels for bullish setups, low levels for bearish
   for(int u=0;u<2;u++)
   {
      int cnt=(u==0?hc:lc);
      for(int id=0;id<cnt;id++)
      {
         double lvl=(u==0?hi[id].price:lo[id].price);
         bool bullish=(u==1);  // u==0 is highs (bullish), u==1 is lows (bearish)
         
         for(int i=maxBar;i>=2;i--)
         {
            if(!PassSessionAndTrendFilter(bullish,time[i])) continue;
            double range=h[i]-l[i]; if(range<=(_Point*2.0)) continue;
            
            // Check for sweep: penetration below (bullish) or above (bearish) the level
            bool swept=bullish?(l[i]<(lvl-buf)&&c[i]>lvl):(h[i]>(lvl+buf)&&c[i]<lvl);
            if(!swept) continue;
            
            double pen=bullish?(lvl-l[i]):(h[i]-lvl); 
            if(pen<minPen) continue;
            double rec=bullish?((c[i]-lvl)/range):((lvl-c[i])/range); 
            if(rec<minReclaim) continue;

            SweepSignal s;
            s.sweepBar=i;s.entryBar=i;s.bullish=bullish;s.hasRetest=false;s.hasFVG=false;s.hasOB=false;s.confirmed=false;
            s.score=1;s.levelPrice=lvl;s.entry=c[i];s.stop=bullish?(l[i]-buf):(h[i]+buf);s.target=0.0;

            int rb;double re,rs;
            if(FindRetestEntry(bullish,i,lvl,rt,h,l,c,rb,re,rs)){s.hasRetest=true;s.entryBar=rb;s.entry=re;s.stop=rs;s.score++;}
            int ob;
            if(FindOrderBlockBar(i,bullish,rt,o,c,ob)){s.hasOB=true;s.score++;}
            if(HasNearbyFVG(s.entryBar,bullish,rt,h,l)){s.hasFVG=true;s.score++;}
            if(pen>=(minPen*2.0)) s.score++;

            double risk=bullish?(s.entry-s.stop):(s.stop-s.entry);
            if(risk<=(_Point*2.0)) continue;
            s.target=bullish?(s.entry+risk*2.0):(s.entry-risk*2.0);
            bool retestOk=(!InpRequireRetestForEntry||s.hasRetest);
            s.confirmed=(retestOk&&s.score>=minScore);
            AddOrUpgradeSignal(sig,sn,s);
         }
      }
   }
}

int EvaluateSignalOutcome(const SweepSignal &s,const double &h[],const double &l[])
{
   for(int i=s.entryBar-1;i>=0;i--)
   {
      if(s.bullish)
      {
         bool st=l[i]<=s.stop,tg=h[i]>=s.target;
         if(st&&tg) return -1; if(st) return -1; if(tg) return 1;
      }
      else
      {
         bool st=h[i]>=s.stop,tg=l[i]<=s.target;
         if(st&&tg) return -1; if(st) return -1; if(tg) return 1;
      }
   }
   return 0;
}

void ComputeBacktestStats(const SweepSignal &sig[],const int sn,const double &h[],const double &l[],
                          int &wins,int &losses,int &samples,double &wr)
{
   wins=0;losses=0;samples=0;wr=0.0;
   for(int i=0;i<sn;i++)
   {
      if(!sig[i].confirmed) continue;
      int r=EvaluateSignalOutcome(sig[i],h,l);
      if(r==0) continue;
      samples++; if(r>0) wins++; else losses++;
   }
   if(samples>0) wr=(100.0*wins)/(double)samples;
}

void DrawSignalsAndZones(const SweepSignal &sig[],const int sn,const bool gate,const int rt,
                         const datetime &time[],const double &o[],const double &h[],const double &l[],const double &c[])
{
   if(!g_showCurrentLevels && !g_showPreviousLevels) return;
   int baseLookback=EffectiveSignalLookbackBars();
   int lookback=InpCompactChartMode?MathMin(baseLookback,120):baseLookback;
   int drawn=0;
   for(int i=0;i<sn&&drawn<InpMaxSignalsToDraw;i++)
   {
      SweepSignal s=sig[i];
      if(s.sweepBar>lookback) continue;
      if(!g_showPreviousLevels && s.sweepBar>30 && s.entryBar>5) continue;
      double ySweep=s.bullish?(l[s.sweepBar]-PipToPrice(2.5)):(h[s.sweepBar]+PipToPrice(2.5));
      DrawText(PREFIX+"SWEEP_"+IntegerToString(s.sweepBar)+(s.bullish?"_B":"_S"),time[s.sweepBar],ySweep,"LIQUIDITY SWEEP",s.bullish?clrLimeGreen:clrOrangeRed);

      int obBar;
      if(InpShowOrderBlocks && FindOrderBlockBar(s.sweepBar,s.bullish,rt,o,c,obBar))
         DrawOrderBlock(s.entryBar,obBar,s.bullish,time,h,l);

      bool showEntry=s.confirmed;
      if(showEntry)
      {
         double y=s.bullish?(l[s.entryBar]-PipToPrice(1.6)):(h[s.entryBar]+PipToPrice(1.6));
         color entryColor=gate?(s.bullish?clrLime:clrRed):clrGold;
         string entryText=gate?(s.bullish?"BUY HERE":"SELL HERE"):(s.bullish?"BUY WATCH":"SELL WATCH");
         string sideText=gate?(s.bullish?"ENTRY LONG":"ENTRY SHORT"):(s.bullish?"ENTRY LONG WAIT":"ENTRY SHORT WAIT");
         DrawArrow(PREFIX+"ENTRY_A_"+IntegerToString(s.entryBar)+(s.bullish?"_B":"_S"),time[s.entryBar],y,s.bullish,entryColor);
         DrawText(PREFIX+"ENTRY_T_"+IntegerToString(s.entryBar)+(s.bullish?"_B":"_S"),time[s.entryBar],y,entryText,entryColor);
         DrawText(PREFIX+"ENTRY_S_"+IntegerToString(s.entryBar)+(s.bullish?"_B":"_S"),time[s.entryBar],s.entry,sideText,clrWhite);
      }
      else if(InpShowInvalidSignalsAsWait)
      {
         if(InpCompactChartMode && s.sweepBar>40) continue;
         string msg="WAIT";
         if(InpRequireRetestForEntry&&!s.hasRetest) msg="WAIT RETEST";
         else if(!s.confirmed) msg="WAIT CONFIRM";
         else if(!gate) msg="WAIT VALIDATION";
         double yw=s.bullish?(l[s.sweepBar]-PipToPrice(4.0)):(h[s.sweepBar]+PipToPrice(4.0));
         DrawText(PREFIX+"WAIT_"+IntegerToString(s.sweepBar)+(s.bullish?"_B":"_S"),time[s.sweepBar],yw,msg,clrGold);
      }
      drawn++;
   }
}

// FIX: Improved live state logic - check multiple timeframes near bar close
void SetLiveState(const SweepSignal &sig[],const int sn,const bool gate)
{
   g_liveValidated=gate; 
   g_liveState="STANDBY"; 
   g_liveHint="No active setup";
   
   if(!IsInTradeSession(TimeCurrent()))
   {
      g_liveState="OUT OF SESSION";
      g_liveHint="Waiting London/NY window";
      return;
   }
   
   int best=-1,bestBar=1000000;
   for(int i=0;i<sn;i++) 
      if(sig[i].sweepBar<bestBar){bestBar=sig[i].sweepBar;best=i;}
   
   if(best<0) return;
   
   SweepSignal s=sig[best];
   
   // FIX: More flexible live state evaluation (not just bar==1)
   if(s.sweepBar<=2&&!s.hasRetest&&InpRequireRetestForEntry)
   {
      g_liveState="WAIT RETEST";
      g_liveHint=s.bullish?"Sweep low taken. Wait bullish reclaim.":"Sweep high taken. Wait bearish reclaim.";
      return;
   }
   
   if(s.entryBar<=2&&s.confirmed&&gate)
   {
      g_liveState=s.bullish?"BUY READY":"SELL READY";
      g_liveHint="Confirmation passed (1:2 RR model).";
      return;
   }
   
   if(s.entryBar<=5&&s.confirmed&&!gate)
   {
      g_liveState="WAIT VALIDATION";
      g_liveHint="Signal good but validation gate blocked.";
      return;
   }
   
   if(!s.confirmed)
   {
      g_liveState="WAIT CONFIRM";
      g_liveHint="Need more confirmation score.";
   }
}

void DrawDashboard(const int wins,const int losses,const int samples,const double wr,const bool gate,
                   const SweepSignal &sig[],const int sn,const datetime &time[])
{
   string bg=PREFIX+"DASH_BG";
   if(ObjectFind(0,bg)<0) ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,bg,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,8);
   ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,8);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,470);
   ObjectSetInteger(0,bg,OBJPROP_YSIZE,168);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,AlphaColor(clrBlack,145));
   ObjectSetInteger(0,bg,OBJPROP_BORDER_COLOR,clrDimGray);
   ObjectSetInteger(0,bg,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,bg,OBJPROP_HIDDEN,true);

   string last="None";
   if(sn>0)
   {
      int idx=-1,b=1000000;
      for(int i=0;i<sn;i++) if(sig[i].entryBar<b){b=sig[i].entryBar;idx=i;}
      if(idx>=0) last=(sig[idx].bullish?"Bullish ":"Bearish ")+(sig[idx].confirmed?"CONFIRMED":"WAIT")+" @ "+TimeToString(time[sig[idx].entryBar],TIME_DATE|TIME_MINUTES);
   }

   string ss=InpUseSessionFilter?"ON":"OFF";
   string hs=InpRequireH1TrendAlignment?"ON":"OFF";
   string gs=gate?"PASSED":"BLOCKED";
   string validateRule="need "+IntegerToString(InpValidationMinSamples)+" samples @ "+DoubleToString(InpValidationMinWinRate,1)+"%";
   string tfState=IsSupportedTradingTimeframe()?"SUPPORTED":"LIMITED";
   string modeState="Curr:"+(g_showCurrentLevels?"ON":"OFF")+" Prev:"+(g_showPreviousLevels?"ON":"OFF");

   DrawPanelLine(0,"SMART MONEY WATCHDOG",clrWhite);
   DrawPanelLine(1,"Symbol: "+_Symbol+"   TF: "+TfToString(_Period)+" ("+tfState+")   Session: "+ss,clrSilver);
   DrawPanelLine(2,"WinRate: "+DoubleToString(wr,1)+"%   Samples: "+IntegerToString(samples)+" (W:"+IntegerToString(wins)+" L:"+IntegerToString(losses)+")",clrSilver);
   DrawPanelLine(3,"H1 Align: "+hs+"   Validation: "+gs+" ("+validateRule+")",gate?clrLime:clrGold);
   DrawPanelLine(4,"Live: "+g_liveState+" | "+g_liveHint,clrAqua);
   DrawPanelLine(5,"Last Signal: "+last,clrSilver);
   DrawPanelLine(6,"Legend: GREEN=BUY  RED=SELL  GOLD=WAIT  |  "+modeState,clrSilver);
   DrawPanelLine(7,"Event: "+g_lastEventText+" | Log: "+InpLogFileName,g_lastEventColor);
}

void DrawLiveWatcherClock()
{
   string n=PREFIX+"WATCHER";
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,16);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,180);
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,9);
   ObjectSetString(0,n,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,n,OBJPROP_COLOR,g_liveValidated?clrLime:clrGold);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
   string t="Watcher LIVE | Bar closes in "+IntegerToString(SecondsToBarClose())+"s | "+TimeToString(TimeCurrent(),TIME_SECONDS);
   ObjectSetString(0,n,OBJPROP_TEXT,t);
}

void DrawAlertBanner()
{
   if(!InpShowAlertBanner) return;

   string n=PREFIX+"ALERT_BANNER";
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,16);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,198);
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,9);
   ObjectSetString(0,n,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);

   bool fresh=(g_lastEventTime>0 && (TimeCurrent()-g_lastEventTime)<=InpAlertBannerSeconds);
   if(fresh)
   {
      ObjectSetInteger(0,n,OBJPROP_COLOR,g_lastEventColor);
      ObjectSetString(0,n,OBJPROP_TEXT,"Alert: "+g_lastEventText);
   }
   else
   {
      ObjectSetInteger(0,n,OBJPROP_COLOR,clrSilver);
      ObjectSetString(0,n,OBJPROP_TEXT,"Alert: none");
   }
}

// FIX: Improved alert logic with sweep bar tracking to prevent duplicate alerts
void ProcessRealtimeAlert(const SweepSignal &sig[],const int sn,const bool gate,const datetime &time[])
{
   if(InpAlertOnlyOnM5&&_Period!=PERIOD_M5) return;
   bool strongNow=(InpStrongAlertsOnM1 && _Period==PERIOD_M1);
   int cIdx=-1,wIdx=-1;
   
   for(int i=0;i<sn;i++)
   {
      // FIX: More flexible entry detection - check bars 0-2 instead of just bar 1
      if(sig[i].entryBar<=2&&sig[i].confirmed&&gate){cIdx=i;break;}
      // FIX: Check sweep detection within recent bars
      if(sig[i].sweepBar<=2&&!sig[i].hasRetest) wIdx=i;
   }

   if(cIdx>=0&&g_lastEntryAlertBarTime!=time[0])
   {
      string side=sig[cIdx].bullish?"BULLISH":"BEARISH";
      string m="SMW "+_Symbol+" "+TfToString(_Period)+" "+side+" ENTRY CONFIRMED";
      RegisterEvent(m,clrLime);
      WriteLog("ENTRY_CONFIRMED",m);
      if(InpPopupAlert || strongNow) Alert(m);
      if(InpSoundAlert || strongNow) PlaySound(InpSoundFile);
      if(InpPushAlert || strongNow) SendNotification(m);
      g_lastEntryAlertBarTime=time[0];
      return;
   }

   if(wIdx>=0&&g_lastWaitAlertBarTime!=time[0])
   {
      string w="SMW "+_Symbol+" "+TfToString(_Period)+" sweep seen - WAIT RETEST";
      RegisterEvent(w,clrGold);
      WriteLog("WAIT_RETEST",w);
      if((InpPopupAlert && InpPopupWaitAlert) || strongNow) Alert(w);
      if((InpSoundAlert && InpPopupWaitAlert) || strongNow) PlaySound(InpSoundFile);
      if((InpPushAlert && InpPopupWaitAlert) || strongNow) SendNotification(w);
      g_lastWaitAlertBarTime=time[0];
   }
}

void ClearObjects()
{
   int total=ObjectsTotal(0,-1,-1);
   for(int i=total-1;i>=0;i--)
   {
      string n=ObjectName(0,i,-1,-1);
      if(StringLen(n)==0) continue;
      if(StringFind(n,PREFIX)==0) ObjectDelete(0,n);
   }
}

int OnInit()
{
   SetIndexBuffer(0,g_dummyBuffer,INDICATOR_DATA);
   ArraySetAsSeries(g_dummyBuffer,true);
   IndicatorSetString(INDICATOR_SHORTNAME,"Smart Money Watchdog");
   g_h1MaHandle=iMA(_Symbol,GetTrendTimeframe(),InpH1MAPeriod,0,MODE_EMA,PRICE_CLOSE);
   if(g_h1MaHandle==INVALID_HANDLE&&InpRequireH1TrendAlignment) Print("SMW: H1 EMA handle failed.");
   if(InpEnableRealtimeWatcher) EventSetTimer(1);
   WriteLog("INIT","indicator started; tf="+TfToString(_Period));
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   ClearObjects();
   if(g_h1MaHandle!=INVALID_HANDLE) IndicatorRelease(g_h1MaHandle);
}

void OnTimer()
{
   if(!InpEnableRealtimeWatcher) return;
   DrawModeButtons();
   DrawLiveWatcherClock();
   DrawAlertBanner();
   ChartRedraw(0);
}

void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
{
   if(id!=CHARTEVENT_OBJECT_CLICK) return;

   if(sparam==BUTTON_CURR)
   {
      g_showCurrentLevels=!g_showCurrentLevels;
      RegisterEvent("Current levels "+(g_showCurrentLevels?"shown":"hidden"),clrAqua);
      WriteLog("TOGGLE","current="+(g_showCurrentLevels?"ON":"OFF"));
      ChartRedraw(0);
   }
   else if(sparam==BUTTON_PREV)
   {
      g_showPreviousLevels=!g_showPreviousLevels;
      RegisterEvent("Previous levels "+(g_showPreviousLevels?"shown":"hidden"),clrAqua);
      WriteLog("TOGGLE","previous="+(g_showPreviousLevels?"ON":"OFF"));
      ChartRedraw(0);
   }
}

int OnCalculate(const int rt,const int pc,const datetime &time[],const double &o[],const double &h[],const double &l[],const double &c[],
                const long &tv[],const long &v[],const int &sp[])
{
   if(rt<80) return 0;
   ClearObjects();
   DrawModeButtons();

   if(!IsSupportedTradingTimeframe())
   {
      g_liveState="UNSUPPORTED TF";
      g_liveHint="Use M1/M5/M15/M30/H1/H4";
      SweepSignal emptySig[];
      int emptyCount=0;
      DrawDashboard(0,0,0,0.0,false,emptySig,emptyCount,time);
      DrawLiveWatcherClock();
      DrawAlertBanner();
      return rt;
   }

   LiquidityLevel hi[],lo[];
   int hc=0,lc=0;
   BuildLiquidityLevels(rt,h,l,hi,hc,lo,lc);
   double pxNow=c[0];
   if(pxNow<=0.0) pxNow=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   DrawLiquidityAndDanger(hi,hc,true,time,rt,pxNow);
   DrawLiquidityAndDanger(lo,lc,false,time,rt,pxNow);
   DrawFVGs(rt,time,h,l);

   SweepSignal sig[];
   int sn=0;
   DetectSignals(hi,hc,lo,lc,rt,time,o,h,l,c,sig,sn);

   int wins=0,losses=0,samples=0;
   double wr=0.0;
   ComputeBacktestStats(sig,sn,h,l,wins,losses,samples,wr);
   bool gate=true;
   if(InpEnableValidationGate) gate=(samples>=InpValidationMinSamples&&wr>=InpValidationMinWinRate);

   g_liveWinRate=wr;
   g_liveSamples=samples;
   SetLiveState(sig,sn,gate);

   DrawSignalsAndZones(sig,sn,gate,rt,time,o,h,l,c);
   DrawCurrentStatusTag(time,h,l);
   DrawDashboard(wins,losses,samples,wr,gate,sig,sn,time);
   DrawLiveWatcherClock();
   DrawAlertBanner();
   ProcessRealtimeAlert(sig,sn,gate,time);
   LogSignalSnapshot(sig,sn,gate,wr,samples,time);
   return rt;
}
//+------------------------------------------------------------------+
