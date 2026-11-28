<#
  게임 스크린샷 UID 가리기 / 크롭 / 리사이즈 - PowerShell 버전 (추가 설치 불필요)

  사용법
    WWImageQuickEdit.bat 더블클릭 → 뜨는 창에 이미지(여러 장)나 폴더를 드래그&드롭
    → [이전 설정 그대로] 또는 [새로 설정] 선택 → 처리
    (bat 아이콘 위에 직접 드롭하면 마지막 설정으로 바로 처리)
    [미리보기]·[실시간 미리보기]로 처리 결과를 저장 없이 먼저 확인 가능
    처리한 항목은 '대기 중'으로 남아 [다시 진행]으로 설정만 바꿔 다시 처리 가능 (새로 드롭하면 교체)
  결과는 기본적으로 원본 옆 'Result' 폴더에 저장됩니다. (설정에서 저장 폴더 직접 지정 가능)
  파일명 끝에 작업 일시가 붙습니다. 예) 스샷_20261031-181700.jpg
  지원 형식: png, jpg, jpeg, bmp  /  저장: 원본 유지, PNG, JPG(품질 조절 가능)
#>

$ErrorActionPreference = 'Stop'
$DropArgs = @($args)
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppVersion = '1.2'   # 창 제목에 표시되는 버전

# ===================== 고정 설정 =====================
# UID 영역: 4K(3840x2160) 기준 px 단위, @(가까운 쪽, 먼 쪽) 거리
#   실제 크기 배율 = min(가로/3840, 세로/2160) → 해상도·화면 비율이 달라도 같은 위치
$UidDesktopRight  = @(70, 423);   $UidDesktopBottom = @(0, 54)    # PC(16:9): 오른쪽·아래 가장자리 기준
$UidLegacyRight    = @(0, 423)                           # 2.2 버전까지(~25.04.28)의 이미지(16:9 일반 화면): UID가 오른쪽 끝에 더 가까움
$UidMobileRight   = @(215, 570);  $UidMobileBottom  = @(0, 75)    # 휴대폰(16:9 외 비율)
$UidCineRight     = @(47, 327);   $UidCineBottom    = @(-19, 54)  # 시네마틱: 검은 띠 제외 화면 아래 기준
$DesktopRatio     = @(1.70, 1.85) # 이 범위의 가로/세로 비율이면 PC 레이아웃, 아니면 휴대폰 레이아웃
$UltraRatioMin    = 2.35          # 이 비율보다 가로로 길면 울트라와이드(21:9·32:9): 시네마틱과 같은 위치 기준(검은 띠 제외 화면 아래·오른쪽 끝)

# 시네마틱 판별: 위/아래 가장자리 평균 밝기가 이 값 이하면 검은 띠로 간주
$LetterboxBand      = 0.04
$LetterboxMaxBright = 6
$LetterboxMinRatio  = 0.03   # 띠 자동 제거 시, 띠 두께가 이 비율 이상일 때만 자름

# 블러 강도·모자이크 블록 크기·단색 색상·JPG 품질은 작업 설정 창에서 바꿈 (기본값은 아래 $Defaults)
$StrengthMin   = 8           # 블러 강도·모자이크 블록 크기 허용 범위 (너무 약하면 UID가 읽힐 수 있음)
$StrengthMax   = 60
$ScaleStrength = $true       # 블러·모자이크 강도를 해상도에 맞춰 조정 (설정값은 4K 기준). $false면 px 그대로 적용
$MosaicHarden  = 0.9         # 모자이크 '강화'를 켰을 때 미리 흐리는 세기 (블록 크기 × 이 비율). 칸 밝기에 남는 글자 흔적을 줄임
$Preview       = $false      # $true: 가리지 않고 빨간 박스만 그림 (위치 확인용)

$OutDirName      = 'Result'
$OldOutDirNames  = @('masked')           # 이전 버전의 결과 폴더 이름 (하위 폴더까지 처리할 때 건너뜀)
$AddTimestamp    = $true                # 결과 파일명 끝에 작업 일시 추가
$TimestampFormat = 'yyyyMMdd-HHmmss'    # 예) 20261031-181700
$Exts            = @('.png', '.jpg', '.jpeg', '.bmp')
$SettingsFile    = Join-Path $ScriptDir 'settings.json'
$LogFile         = Join-Path $ScriptDir 'error.log'

# 작업 옵션 기본값 (창에서 선택한 값은 SettingsFile에 저장되어 다음에 재사용)
$Defaults = [ordered]@{
    mask           = $true
    legacy_uid     = $false        # 2.2 버전까지(~25.04.28)의 이미지(16:9)의 옛날 UID 위치로 가리기
    mask_mode      = 'blur'        # blur | pixelate | fill | inpaint(자연스럽게 채우기)
    blur_radius    = 14            # 블러 강도 (4K 기준)
    pixel_block    = 14            # 모자이크 블록 크기 (4K 기준)
    pixel_harden   = $false        # 모자이크 강화: 미리 흐린 뒤 모자이크 (글자 흔적 줄임)
    fill_color     = '#000000'     # 단색 덮기 색상
    crop           = 'none'        # none | letterbox | custom
    crop_pillar    = $false        # 레터박스 제거 시 울트라와이드 좌우 검은 띠도 제거
    crop_unit      = 'percent'     # percent | px
    crop_margin    = @(0.0, 0.0, 0.0, 0.0)   # 각 가장자리에서 잘라낼 양: 왼쪽, 위, 오른쪽, 아래
    resize         = $false
    resize_unit    = 'percent'     # percent | px
    resize_percent = 50
    resize_width   = 1920
    format         = 'original'    # original | png | jpg
    jpg_quality    = 95
    out_custom     = $false        # $true면 out_dir에 저장, $false면 원본 폴더\Result
    out_dir        = ''
    keep_structure = $false        # 직접 지정 저장 시 하위 폴더까지 처리하고 원본 폴더 구조 유지
    last_out       = ''            # 최근 결과 폴더 (자동 기록)
}
# =====================================================

$MaskModes = [ordered]@{ blur = '블러'; pixelate = '모자이크'; fill = '단색 덮기'; inpaint = '자연스럽게 채우기' }
$CropModes = [ordered]@{ none = '안 함'; letterbox = '시네마틱 레터박스 제거'; custom = '직접 지정' }
$Formats   = [ordered]@{ original = '원본 유지'; png = 'PNG'; jpg = 'JPG' }
$Units     = [ordered]@{ percent = '비율 (%)'; px = '픽셀 (px)' }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Show-Error([string]$msg, [switch]$Fatal) {
    try { Set-Content -LiteralPath $LogFile -Value $msg -Encoding UTF8 } catch {}
    try { [void][System.Windows.Forms.MessageBox]::Show($msg, '이미지 간편수정 - 오류', 'OK', 'Error') }
    catch { Write-Host $msg }
    if ($Fatal) { exit 1 }
}

# ---------------- 이미지 처리 엔진 (C#, 실행 시 자동 컴파일) ----------------
$CsCode = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public class UidOpts
{
    public bool Mask = true;
    public string MaskMode = "blur";
    // UID 영역: 4K(3840x2160) 기준 px, {가까운 쪽, 먼 쪽} 거리
    public double[] DeskRight  = new double[] { 70, 423 };
    public double[] LegacyRight = new double[] { 0, 423 };   // 2.2 버전까지(~25.04.28)의 이미지(16:9 일반 화면)의 UID 위치
    public bool LegacyUid = false;
    public double[] DeskBottom = new double[] { 0, 54 };
    public double[] MobRight   = new double[] { 215, 570 };
    public double[] MobBottom  = new double[] { 0, 75 };
    public double[] CineRight  = new double[] { 47, 327 };
    public double[] CineBottom = new double[] { -19, 54 };
    public double DeskRatioMin = 1.70;
    public double DeskRatioMax = 1.85;
    public double UltraRatioMin = 2.35;  // 이 비율보다 가로로 길면 울트라와이드(21:9·32:9) 화면으로 판별
    public int PixelBlock = 14;          // 4K 기준
    public double MosaicPreBlur = 0;     // 모자이크 전에 미리 흐리는 세기 (칸 크기 × 이 비율). 0이면 끔 (기본 모자이크)
                                         // '강화'를 켜면 PS의 $MosaicHarden(0.9)이 들어옴. 0.4·0.6은 강도 8에서 글자 윤곽이 남았고 0.9에서 거의 사라짐
    public double BlurRadius = 14;       // 4K 기준
    public bool ScaleStrength = true;    // 강도를 해상도에 맞춰 조정
    public int FillR = 0, FillG = 0, FillB = 0;
    public string Crop = "none";
    public bool CropPillar = false;      // letterbox 크롭 시 좌우 검은 띠도 제거 (울트라와이드)
    public string CropUnit = "percent";  // percent | px
    public double[] CropMargin = new double[] { 0, 0, 0, 0 };   // 왼쪽, 위, 오른쪽, 아래에서 잘라낼 양
    public bool Resize = false;
    public string ResizeUnit = "percent";   // percent | px
    public double ResizePercent = 50;
    public int ResizeWidth = 1920;
    public long JpgQuality = 95;
    public double LbBand = 0.04;
    public double LbMaxBright = 6;
    public double LbMinRatio = 0.03;
    public bool Preview = false;
}

public static class UidImg
{
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    // 반환값: 처리 내역 토큰 (normal/mobile/cine, lb, crop, w1920)
    public static string Process(string inPath, string outPath, UidOpts o)
    {
        bool hasAlpha; Bitmap orig, masked; Rectangle box;
        List<string> notes = new List<string>();
        Bitmap bmp = Render(inPath, o, notes, false, out hasAlpha, out orig, out masked, out box);
        try { Save(bmp, outPath, o.JpgQuality, hasAlpha); }
        finally { bmp.Dispose(); }
        return string.Join(",", notes.ToArray());
    }

    // 미리보기 결과: 최종 이미지, 원본, UID 부분 원본/결과 비교(가리기 안 하면 null)
    public class PreviewResult
    {
        public Bitmap Final, Orig, Zoom;
        public string Notes;
        public void Dispose()
        {
            if (Final != null) Final.Dispose();
            if (Orig != null) Orig.Dispose();
            if (Zoom != null) Zoom.Dispose();
        }
    }

    // 파일을 저장하지 않고 처리 결과만 만들어 돌려줌
    public static PreviewResult Preview(string inPath, UidOpts o)
    {
        bool hasAlpha; Bitmap orig, masked; Rectangle box;
        List<string> notes = new List<string>();
        Bitmap fin = Render(inPath, o, notes, true, out hasAlpha, out orig, out masked, out box);
        PreviewResult pr = new PreviewResult();
        pr.Final = fin; pr.Orig = orig; pr.Notes = string.Join(",", notes.ToArray());
        if (masked != null)
        {
            if (box.Width > 0 && box.Height > 0) pr.Zoom = ZoomCompare(orig, masked, box);
            masked.Dispose();
        }
        return pr;
    }

    // UID 주변을 잘라 위(원본)·아래(결과)로 붙인 비교 이미지
    static Bitmap ZoomCompare(Bitmap orig, Bitmap masked, Rectangle box)
    {
        int dx = Math.Max(box.Height * 2, box.Width / 4), dy = (int)(box.Height * 1.2);
        Rectangle reg = Rectangle.Intersect(new Rectangle(box.X - dx, box.Y - dy, box.Width + 2 * dx, box.Height + 2 * dy),
                                            new Rectangle(0, 0, orig.Width, orig.Height));
        int gap = Math.Max(4, reg.Height / 25);
        Bitmap z = new Bitmap(reg.Width, reg.Height * 2 + gap, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(z))
        {
            g.Clear(Color.FromArgb(60, 60, 60));
            g.DrawImage(orig, new Rectangle(0, 0, reg.Width, reg.Height), reg, GraphicsUnit.Pixel);
            g.DrawImage(masked, new Rectangle(0, reg.Height + gap, reg.Width, reg.Height), reg, GraphicsUnit.Pixel);
            float em = Math.Max(14f, reg.Height / 6.5f);
            DrawBadge(g, "원본", em, Color.FromArgb(230, 45, 45, 45), new PointF(em * 0.45f, em * 0.45f));
            DrawBadge(g, "결과", em, Color.FromArgb(240, 0, 103, 192), new PointF(em * 0.45f, reg.Height + gap + em * 0.45f));
        }
        return z;
    }

    // 둥근 배지 + 흰 굵은 글씨. 글자 윤곽의 실제 경계로 가운데를 맞춤 (글꼴 여백 때문에 쏠리지 않게)
    static void DrawBadge(Graphics g, string text, float em, Color fill, PointF at)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        using (GraphicsPath glyph = new GraphicsPath())
        {
            using (FontFamily ff = new FontFamily("Malgun Gothic"))
                glyph.AddString(text, ff, (int)FontStyle.Bold, em, PointF.Empty, StringFormat.GenericTypographic);
            RectangleF gb = glyph.GetBounds();
            float px = em * 0.55f, py = em * 0.32f;
            RectangleF box = new RectangleF(at.X, at.Y, gb.Width + 2 * px, gb.Height + 2 * py);
            float rad = box.Height / 2f;
            using (GraphicsPath p = new GraphicsPath())
            {
                p.AddArc(box.X, box.Y, 2 * rad, 2 * rad, 90, 180);
                p.AddArc(box.Right - 2 * rad, box.Y, 2 * rad, 2 * rad, 270, 180);
                p.CloseFigure();
                using (SolidBrush b = new SolidBrush(fill)) g.FillPath(b, p);
                using (Pen pen = new Pen(Color.FromArgb(150, 255, 255, 255), Math.Max(1f, em / 14f))) g.DrawPath(pen, p);
            }
            using (Matrix m = new Matrix())
            {
                m.Translate(box.X + px - gb.X, box.Y + py - gb.Y);
                glyph.Transform(m);
            }
            g.FillPath(Brushes.White, glyph);
        }
    }

    // 처리 본체. keep이면 orig(원본 사본)·masked(가리기 직후, 크롭 전 사본)도 만들어 줌
    static Bitmap Render(string inPath, UidOpts o, List<string> notes, bool keep, out bool hasAlpha,
                         out Bitmap orig, out Bitmap masked, out Rectangle box)
    {
        orig = null; masked = null; box = Rectangle.Empty;
        Bitmap bmp = Load(inPath, out hasAlpha);
        try
        {
            if (keep) orig = bmp.Clone(new Rectangle(0, 0, bmp.Width, bmp.Height), PixelFormat.Format32bppArgb);
            int stride;
            byte[] buf = GetBytes(bmp, out stride);
            double[] rows = RowMeans(buf, stride, bmp.Width, bmp.Height);
            bool cine = IsCinematic(rows, o);
            int[] lb = cine ? LetterboxRows(rows, bmp.Height, o) : null;
            bool wide = !cine && (double)bmp.Width / bmp.Height > o.UltraRatioMin;   // 위아래 띠 없는 울트라와이드 화면
            int[] cb = (cine || wide) ? PillarCols(buf, stride, bmp.Width, bmp.Height, lb, o) : null;   // 좌우 검은 띠를 뺀 화면 범위
            string layout;
            double scale;
            Rectangle r = UidBox(bmp.Width, bmp.Height, cine || wide, wide, lb, cb, o, out layout, out scale);
            notes.Add(layout);
            if (o.Mask) box = r;

            // 1) UID 가리기
            if (o.Mask && r.Width > 0 && r.Height > 0)
            {
                if (o.Preview)
                {
                    using (Graphics g = Graphics.FromImage(bmp))
                    using (Pen p = new Pen(Color.Red, Math.Max(2, bmp.Width / 400)))
                        g.DrawRectangle(p, r);
                }
                else
                {
                    if (o.MaskMode == "fill") Fill(buf, stride, r, o);
                    else
                    {
                        // 블러·모자이크·채우기는 실제 화면 영역(검은 띠, 아래 끝 어두운 줄 제외) 안에서만 처리
                        // → 검은 띠 색이 섞여 번지지 않음. 상자 중 띠 부분은 띠 색으로 이어 칠함
                        int px0 = cb != null ? cb[0] : 0, px1 = cb != null ? cb[1] : bmp.Width;
                        int py0 = lb != null ? lb[0] : 0, py1 = lb != null ? lb[1] : bmp.Height;
                        Rectangle pic = new Rectangle(px0, py0, px1 - px0, py1 - py0);
                        Rectangle inner = PrepareBox(buf, stride, r, ref pic, scale);
                        double sg = o.ScaleStrength ? o.BlurRadius * scale : o.BlurRadius;
                        if (inner.Width <= 0 || inner.Height <= 0) { }
                        else if (o.MaskMode == "inpaint")
                        {
                            if (!Inpaint(buf, stride, inner, pic, scale))
                            {
                                // 주변에서 가져올 조각이 없을 만큼 작은 이미지 → 블러로 대신
                                Blur(buf, stride, inner, Math.Max(1.0, sg));
                                notes.Add("inpaintfb");
                            }
                        }
                        else if (o.MaskMode == "pixelate")
                        {
                            int blk = Math.Max(2, o.ScaleStrength ? (int)Math.Round(o.PixelBlock * scale) : o.PixelBlock);
                            // 먼저 흐려 글자를 여러 칸으로 퍼뜨린 뒤 칸 평균 → 칸마다 밝기 차이(숫자를 추정할 단서)가 줄어듦
                            if (o.MosaicPreBlur > 0) Blur(buf, stride, inner, Math.Max(1.0, blk * o.MosaicPreBlur));
                            Pixelate(buf, stride, inner, blk);
                        }
                        else Blur(buf, stride, inner, Math.Max(1.0, sg));
                    }
                    SetBytes(bmp, buf);
                }
            }
            if (keep && o.Mask) masked = bmp.Clone(new Rectangle(0, 0, bmp.Width, bmp.Height), PixelFormat.Format32bppArgb);

            // 2) 크롭
            if (o.Crop == "letterbox")
            {
                bool usePillar = o.CropPillar && cb != null;
                if (lb != null || usePillar)
                {
                    int cy0 = lb != null ? lb[0] : 0, cy1 = lb != null ? lb[1] : bmp.Height;
                    int cx0 = usePillar ? cb[0] : 0, cx1 = usePillar ? cb[1] : bmp.Width;
                    bmp = Swap(bmp, bmp.Clone(new Rectangle(cx0, cy0, cx1 - cx0, cy1 - cy0), PixelFormat.Format32bppArgb));
                    if (lb != null) notes.Add("lb");
                    if (usePillar) notes.Add("pillar");
                }
            }
            else if (o.Crop == "custom")
            {
                Rectangle c = CropRect(bmp.Width, bmp.Height, o);
                if (c.Width > 0 && c.Height > 0)
                {
                    if (c.Width != bmp.Width || c.Height != bmp.Height)
                    {
                        bmp = Swap(bmp, bmp.Clone(c, PixelFormat.Format32bppArgb));
                        notes.Add("crop");
                    }
                }
                else notes.Add("cropskip");   // 잘라낼 양이 이미지보다 커서 건너뜀
            }

            // 3) 리사이즈 (확대는 안 함)
            int nw = 0;
            if (o.Resize)
            {
                if (o.ResizeUnit == "percent")
                {
                    if (o.ResizePercent > 0 && o.ResizePercent < 100)
                        nw = Math.Max(1, (int)Math.Round(bmp.Width * o.ResizePercent / 100.0));
                }
                else nw = o.ResizeWidth;
            }
            if (nw > 0 && nw < bmp.Width)
            {
                int nh = Math.Max(1, (int)Math.Round(bmp.Height * (double)nw / bmp.Width));
                bmp = Swap(bmp, ResizeHQ(bmp, nw, nh));
                notes.Add("w" + nw);
            }
            return bmp;
        }
        catch
        {
            bmp.Dispose();
            if (orig != null) { orig.Dispose(); orig = null; }
            if (masked != null) { masked.Dispose(); masked = null; }
            throw;
        }
    }

    // UID 영역 계산: 크기 배율 = min(가로/3840, 세로/2160), 오른쪽·아래 가장자리 기준
    static Rectangle UidBox(int w, int h, bool cine, bool wide, int[] lb, int[] cb, UidOpts o, out string layout, out double scale)
    {
        double s, edge;
        double right = w;   // 오른쪽 기준선 (시네마틱에서 좌우 검은 띠가 있으면 화면 영역의 오른쪽 끝)
        double[] rr, bb;
        if (cine)
        {
            int top = lb != null ? lb[0] : 0, bottom = lb != null ? lb[1] : h;
            s = Math.Min(w / 3840.0, (bottom - top) / 1620.0);
            rr = o.CineRight; bb = o.CineBottom; edge = bottom; layout = wide ? "ultra" : "cine";
            if (cb != null) right = cb[1];
        }
        else
        {
            double ratio = (double)w / h;
            bool mobile = ratio < o.DeskRatioMin || ratio > o.DeskRatioMax;
            s = Math.Min(w / 3840.0, h / 2160.0);
            rr = mobile ? o.MobRight : (o.LegacyUid ? o.LegacyRight : o.DeskRight);
            bb = mobile ? o.MobBottom : o.DeskBottom;
            edge = h; layout = mobile ? "mobile" : "normal";
        }
        scale = s;
        int l = Clamp((int)(right - rr[1] * s), 0, w);
        int t = Clamp((int)(edge - bb[1] * s), 0, h);
        int r = Clamp((int)Math.Ceiling(right - rr[0] * s), 0, w);
        int b = Clamp((int)Math.Ceiling(edge - bb[0] * s), 0, h);
        return new Rectangle(l, t, Math.Max(0, r - l), Math.Max(0, b - t));
    }

    static Bitmap Swap(Bitmap oldBmp, Bitmap newBmp)
    {
        oldBmp.Dispose();
        return newBmp;
    }

    static int Clamp(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }

    static Bitmap Load(string path, out bool hasAlpha)
    {
        byte[] data = File.ReadAllBytes(path);   // 파일 잠금 방지
        using (MemoryStream ms = new MemoryStream(data))
        using (Image src = Image.FromStream(ms, false, true))
        {
            hasAlpha = Image.IsAlphaPixelFormat(src.PixelFormat);
            Bitmap bmp = new Bitmap(src.Width, src.Height, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.CompositingMode = CompositingMode.SourceCopy;
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.DrawImage(src, new Rectangle(0, 0, src.Width, src.Height), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel);
            }
            return bmp;
        }
    }

    static byte[] GetBytes(Bitmap b, out int stride)
    {
        BitmapData d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        stride = d.Stride;
        byte[] buf = new byte[stride * b.Height];
        Marshal.Copy(d.Scan0, buf, 0, buf.Length);
        b.UnlockBits(d);
        return buf;
    }

    static void SetBytes(Bitmap b, byte[] buf)
    {
        BitmapData d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        Marshal.Copy(buf, 0, d.Scan0, buf.Length);
        b.UnlockBits(d);
    }

    // 크롭: 각 가장자리에서 잘라낼 양(비율 % 또는 px)을 뺀 나머지 영역
    static Rectangle CropRect(int w, int h, UidOpts o)
    {
        double l = Math.Max(0, o.CropMargin[0]), t = Math.Max(0, o.CropMargin[1]);
        double r = Math.Max(0, o.CropMargin[2]), b = Math.Max(0, o.CropMargin[3]);
        if (o.CropUnit == "percent")
        {
            l = w * l / 100.0; r = w * r / 100.0;
            t = h * t / 100.0; b = h * b / 100.0;
        }
        int x0 = Clamp((int)Math.Round(l), 0, w);
        int y0 = Clamp((int)Math.Round(t), 0, h);
        int x1 = Clamp((int)Math.Round(w - r), 0, w);
        int y1 = Clamp((int)Math.Round(h - b), 0, h);
        return new Rectangle(x0, y0, Math.Max(0, x1 - x0), Math.Max(0, y1 - y0));
    }

    // 각 행의 평균 밝기 (ITU-R 601 휘도)
    static double[] RowMeans(byte[] buf, int stride, int w, int h)
    {
        double[] m = new double[h];
        for (int y = 0; y < h; y++)
        {
            long s = 0;
            int k = y * stride;
            for (int x = 0; x < w; x++, k += 4)
                s += buf[k + 2] * 299 + buf[k + 1] * 587 + buf[k] * 114;
            m[y] = s / 1000.0 / w;
        }
        return m;
    }

    // 시네마틱 화면 높이 안에서 좌우 검은 띠를 찾아 실제 화면의 [왼쪽, 오른쪽) 열을 반환 (띠가 없거나 너무 얇으면 null)
    static int[] PillarCols(byte[] buf, int stride, int w, int h, int[] lb, UidOpts o)
    {
        int y0 = lb != null ? lb[0] : 0, y1 = lb != null ? lb[1] : h;
        if (y1 - y0 < 1) return null;
        long[] sum = new long[w];
        for (int y = y0; y < y1; y++)
        {
            int k = y * stride;
            for (int x = 0; x < w; x++, k += 4)
                sum[x] += buf[k + 2] * 299 + buf[k + 1] * 587 + buf[k] * 114;
        }
        double div = 1000.0 * (y1 - y0);
        int left = -1, right = -1;
        for (int x = 0; x < w; x++) if (sum[x] / div > o.LbMaxBright) { left = x; break; }
        if (left < 0) return null;
        for (int x = w - 1; x >= 0; x--) if (sum[x] / div > o.LbMaxBright) { right = x + 1; break; }
        if (left < w * o.LbMinRatio && (w - right) < w * o.LbMinRatio) return null;
        return new int[] { left, right };
    }

    static bool IsCinematic(double[] rows, UidOpts o)
    {
        int h = rows.Length;
        int band = Math.Max(1, (int)(h * o.LbBand));
        double top = 0, bottom = 0;
        for (int i = 0; i < band; i++) { top += rows[i]; bottom += rows[h - 1 - i]; }
        return top / band <= o.LbMaxBright && bottom / band <= o.LbMaxBright;
    }

    // 검은 띠 안의 얇은 밝은 줄(태블릿 홈 표시줄 등)은 화면으로 보지 않음: 이 두께 미만의 밝은 줄 묶음은 건너뜀
    const double LbMinRunRatio = 0.012;

    static int[] LetterboxRows(double[] rows, int h, UidOpts o)
    {
        int minRun = Math.Max(4, (int)(h * LbMinRunRatio));
        int top = -1, bottom = -1;
        for (int y = 0; y < h; y++)
        {
            if (rows[y] <= o.LbMaxBright) continue;
            int e = y; while (e < h && rows[e] > o.LbMaxBright) e++;
            if (e - y >= minRun) { top = y; break; }
            y = e;   // 얇은 줄 건너뜀
        }
        if (top < 0) return null;
        for (int y = h - 1; y >= 0; y--)
        {
            if (rows[y] <= o.LbMaxBright) continue;
            int e = y; while (e >= 0 && rows[e] > o.LbMaxBright) e--;
            if (y - e >= minRun) { bottom = y + 1; break; }
            y = e;
        }
        if (bottom <= top) return null;
        if (top < h * o.LbMinRatio && (h - bottom) < h * o.LbMinRatio) return null;
        return new int[] { top, bottom };
    }

    static void Fill(byte[] buf, int stride, Rectangle r, UidOpts o)
    {
        for (int y = r.Top; y < r.Bottom; y++)
            for (int x = r.Left; x < r.Right; x++)
            {
                int k = y * stride + x * 4;
                buf[k] = (byte)o.FillB; buf[k + 1] = (byte)o.FillG; buf[k + 2] = (byte)o.FillR; buf[k + 3] = 255;
            }
    }

    // 영역을 block 크기 칸으로 평균 낸 뒤 칸 단위로 채움 (Pillow BOX 축소 + NEAREST 확대와 동일 원리)
    static void Pixelate(byte[] buf, int stride, Rectangle r, int block)
    {
        int w = r.Width, h = r.Height;
        int sw = Math.Max(1, w / block), sh = Math.Max(1, h / block);
        byte[] cells = new byte[sw * sh * 4];
        for (int j = 0; j < sh; j++)
        {
            int y0 = r.Y + j * h / sh, y1 = r.Y + (j + 1) * h / sh;
            for (int i = 0; i < sw; i++)
            {
                int x0 = r.X + i * w / sw, x1 = r.X + (i + 1) * w / sw;
                long s0 = 0, s1 = 0, s2 = 0, s3 = 0; int n = 0;
                for (int y = y0; y < y1; y++)
                    for (int x = x0; x < x1; x++)
                    {
                        int k = y * stride + x * 4;
                        s0 += buf[k]; s1 += buf[k + 1]; s2 += buf[k + 2]; s3 += buf[k + 3]; n++;
                    }
                if (n == 0) n = 1;
                int ci = (j * sw + i) * 4;
                cells[ci] = (byte)((s0 + n / 2) / n); cells[ci + 1] = (byte)((s1 + n / 2) / n);
                cells[ci + 2] = (byte)((s2 + n / 2) / n); cells[ci + 3] = (byte)((s3 + n / 2) / n);
            }
        }
        // NEAREST 확대 (Pillow와 같은 좌표 매핑)
        for (int y = 0; y < h; y++)
        {
            int j = Math.Min(sh - 1, (int)((y + 0.5) * sh / h));
            for (int x = 0; x < w; x++)
            {
                int i = Math.Min(sw - 1, (int)((x + 0.5) * sw / w));
                int ci = (j * sw + i) * 4, k = (r.Y + y) * stride + (r.X + x) * 4;
                buf[k] = cells[ci]; buf[k + 1] = cells[ci + 1]; buf[k + 2] = cells[ci + 2]; buf[k + 3] = cells[ci + 3];
            }
        }
    }

    // 가우시안 블러: Pillow와 같은 방식 (확장 박스 블러 3회, 가로→세로, 가장자리 반복)
    static void Blur(byte[] buf, int stride, Rectangle r, double sigma)
    {
        if (sigma <= 0) return;
        int w = r.Width, h = r.Height;
        const int passes = 3;
        double s2 = sigma * sigma / passes;
        double L = Math.Sqrt(12.0 * s2 + 1.0);
        int l = (int)Math.Floor((L - 1.0) / 2.0);
        double a = (2 * l + 1) * (l * (l + 1) - 3 * s2) / (6 * (s2 - (l + 1) * (l + 1)));

        int n = Math.Max(w, h);
        double[] line = new double[n], outl = new double[n];
        double[] p = new double[w * h];
        for (int c = 0; c < 4; c++)
        {
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                    p[y * w + x] = buf[(r.Y + y) * stride + (r.X + x) * 4 + c];

            for (int pass = 0; pass < passes; pass++)
                for (int y = 0; y < h; y++)
                {
                    for (int x = 0; x < w; x++) line[x] = p[y * w + x];
                    Box1D(line, outl, w, l, a);
                    for (int x = 0; x < w; x++) p[y * w + x] = outl[x];
                }
            for (int pass = 0; pass < passes; pass++)
                for (int x = 0; x < w; x++)
                {
                    for (int y = 0; y < h; y++) line[y] = p[y * w + x];
                    Box1D(line, outl, h, l, a);
                    for (int y = 0; y < h; y++) p[y * w + x] = outl[y];
                }

            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                {
                    double v = Math.Round(p[y * w + x]);
                    buf[(r.Y + y) * stride + (r.X + x) * 4 + c] = (byte)(v < 0 ? 0 : (v > 255 ? 255 : v));
                }
        }
    }

    static void Box1D(double[] src, double[] dst, int n, int l, double a)
    {
        double norm = 1.0 / (2 * l + 1 + 2 * a);
        int last = n - 1;
        for (int i = 0; i < n; i++)
        {
            double s = 0;
            for (int k = -l; k <= l; k++) s += src[Clamp(i + k, 0, last)];
            s += a * (src[Clamp(i - l - 1, 0, last)] + src[Clamp(i + l + 1, 0, last)]);
            dst[i] = s * norm;
        }
    }

    // ================= 자연스럽게 채우기 =================
    // 다중 해상도 패치 채우기 (Wexler 2007 + PatchMatch) + 경계 색 보정(Poisson)
    // 주변에서 비슷한 작은 조각을 찾아 여러 장을 겹쳐 평균 내고, 작은 해상도에서 큰 구조를 먼저 잡은 뒤 점점 키움
    const int InpaintPatch = 3;        // 패치 반지름 (7x7, 모든 단계 공통)
    const double InpaintMargin = 120;  // 조각을 찾을 범위: UID 상자 바깥 여백 (4K 기준)
    const int InpaintCoarse = 10;      // 가장 작은 단계에서 상자 높이가 이 값(px) 이하가 되도록 단계 수 결정

    const double InpaintEdgeBand = 6;  // 화면 아래 끝의 얇은 어두운 줄로 볼 최대 두께 (4K 기준)

    // 가리기 전 준비: 화면 아래 끝 어두운 줄을 pic에서 빼고, 상자 중 화면 밖 줄은 띠 색으로 칠함
    // 반환: 상자 중 실제로 가릴 부분(화면 안)
    static Rectangle PrepareBox(byte[] buf, int stride, Rectangle r, ref Rectangle pic, double s)
    {
        int m = Math.Max(8, (int)Math.Round(InpaintMargin * s));
        int imgW = stride / 4;

        // 화면 아래 끝의 얇은 어두운 줄(테두리·1px 검은 줄 등)은 채울 영역·조각 탐색에서 빼고 줄 그대로 이어 줌
        // (그대로 두면 경계 색 보정이 검은색을 위로 번지게 함)
        if (r.Bottom >= pic.Bottom)
        {
            int band = EdgeBand(buf, stride, r, pic, m, Math.Max(2, (int)Math.Round(InpaintEdgeBand * s)));
            if (band > 0) pic = new Rectangle(pic.X, pic.Y, pic.Width, pic.Height - band);
        }

        // 상자 중 화면 밖(시네마틱 검은 띠, 아래 끝 어두운 줄) 줄은 상자 왼쪽·오른쪽 바깥 색을 이어 칠함
        int lx = r.Left - 1, rx = r.Right;
        for (int y = r.Top; y < r.Bottom; y++)
        {
            if (y >= pic.Top && y < pic.Bottom) continue;
            bool hasL = lx >= 0, hasR = rx < imgW;
            for (int x = r.Left; x < r.Right; x++)
            {
                int k = y * stride + x * 4;
                double t = (x - lx) / (double)(rx - lx);
                for (int ch = 0; ch < 3; ch++)
                {
                    int vl = hasL ? buf[y * stride + lx * 4 + ch] : -1, vr = hasR ? buf[y * stride + rx * 4 + ch] : -1;
                    int v = (hasL && hasR) ? (int)Math.Round(vl + (vr - vl) * t) : (hasL ? vl : (hasR ? vr : 0));
                    buf[k + ch] = (byte)v;
                }
                buf[k + 3] = 255;
            }
        }
        return Rectangle.Intersect(r, pic);
    }

    // hole: 채울 영역(PrepareBox 결과), pic: 조각을 가져올 수 있는 화면 영역. 반환: false면 가져올 조각이 없어 채우지 못함
    static bool Inpaint(byte[] buf, int stride, Rectangle hole, Rectangle pic, double s)
    {
        if (hole.Width <= 0 || hole.Height <= 0) return true;
        int m = Math.Max(8, (int)Math.Round(InpaintMargin * s));

        Rectangle roi = Rectangle.FromLTRB(Math.Max(pic.Left, hole.Left - m), Math.Max(pic.Top, hole.Top - m),
                                           Math.Min(pic.Right, hole.Right + m), Math.Min(pic.Bottom, hole.Bottom + m));
        bool[] mask = new bool[roi.Width * roi.Height];
        for (int y = hole.Top; y < hole.Bottom; y++)
            for (int x = hole.Left; x < hole.Right; x++) mask[(y - roi.Y) * roi.Width + (x - roi.X)] = true;
        int levels = 0;
        while ((hole.Height >> levels) > InpaintCoarse) levels++;
        return FillEM(buf, stride, mask, roi, InpaintPatch, levels);
    }

    // 화면 아래 끝에서 위쪽보다 확연히 어두운 줄이 몇 줄 있는지 (상자 양옆 띠에서 측정, 최대 maxBand)
    static int EdgeBand(byte[] buf, int stride, Rectangle r, Rectangle pic, int m, int maxBand)
    {
        int x0 = Math.Max(pic.Left, r.Left - m), x1 = Math.Min(pic.Right, r.Right + m);
        int bottom = pic.Bottom;
        if (bottom - pic.Top < maxBand + 8) return 0;
        Func<int, double> rowMean = delegate(int y)
        {
            long sum = 0; int n = 0;
            for (int x = x0; x < x1; x++)
            {
                if (x >= r.Left && x < r.Right) continue;   // UID 글자 부분은 빼고 잼
                int k = y * stride + x * 4;
                sum += buf[k + 2] * 299 + buf[k + 1] * 587 + buf[k] * 114; n++;
            }
            return n > 0 ? sum / 1000.0 / n : -1;
        };
        double refSum = 0; int refN = 0;
        for (int y = bottom - maxBand - 6; y < bottom - maxBand; y++) { double v = rowMean(y); if (v >= 0) { refSum += v; refN++; } }
        if (refN == 0) return 0;
        double refL = refSum / refN;
        double thr = refL - Math.Max(4, refL * 0.2);
        int band = 0;
        while (band < maxBand)
        {
            double v = rowMean(bottom - 1 - band);
            if (v < 0 || v >= thr) break;
            band++;
        }
        return band;
    }

    class Lv
    {
        public int W, H;
        public float[] c;      // 색 (BGR 3채널)
        public bool[] hole;    // 채울 영역
        public bool[] ok;      // 원본 패치 중심으로 쓸 수 있는 점 (패치 전체가 채울 영역 밖)
        public int[] okList;
    }

    static Lv MakeLv(int W, int H, float[] c, bool[] hole, int hp)
    {
        Lv L = new Lv(); L.W = W; L.H = H; L.c = c; L.hole = hole;
        int[] integ = new int[(W + 1) * (H + 1)];
        for (int y = 0; y < H; y++)
        {
            int run = 0;
            for (int x = 0; x < W; x++)
            {
                run += hole[y * W + x] ? 1 : 0;
                integ[(y + 1) * (W + 1) + x + 1] = integ[y * (W + 1) + x + 1] + run;
            }
        }
        L.ok = new bool[W * H];
        List<int> lst = new List<int>();
        for (int y = hp; y < H - hp; y++)
            for (int x = hp; x < W - hp; x++)
            {
                int x0 = x - hp, y0 = y - hp, x1 = x + hp + 1, y1 = y + hp + 1;
                int n = integ[y1 * (W + 1) + x1] - integ[y0 * (W + 1) + x1] - integ[y1 * (W + 1) + x0] + integ[y0 * (W + 1) + x0];
                if (n == 0) { L.ok[y * W + x] = true; lst.Add(y * W + x); }
            }
        L.okList = lst.ToArray();
        return L;
    }

    // 2배 축소 (채울 영역은 하나라도 걸치면 채울 영역)
    static Lv Down(Lv f, int hp)
    {
        int W = (f.W + 1) / 2, H = (f.H + 1) / 2;
        float[] c = new float[W * H * 3];
        bool[] hole = new bool[W * H];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                float b = 0, g = 0, r = 0; int n = 0; bool h = false;
                for (int dy = 0; dy < 2; dy++)
                    for (int dx = 0; dx < 2; dx++)
                    {
                        int xx = 2 * x + dx, yy = 2 * y + dy;
                        if (xx >= f.W || yy >= f.H) continue;
                        int i = yy * f.W + xx;
                        b += f.c[i * 3]; g += f.c[i * 3 + 1]; r += f.c[i * 3 + 2]; n++;
                        if (f.hole[i]) h = true;
                    }
                int o = (y * W + x) * 3;
                c[o] = b / n; c[o + 1] = g / n; c[o + 2] = r / n;
                hole[y * W + x] = h;
            }
        return MakeLv(W, H, c, hole, hp);
    }

    // 가장 작은 단계의 초기값: 바깥에서 안쪽으로 이웃 평균을 한 겹씩 채움
    static void OnionInit(Lv L)
    {
        int W = L.W, H = L.H;
        bool[] known = new bool[W * H];
        int remain = 0;
        for (int i = 0; i < W * H; i++) { known[i] = !L.hole[i]; if (L.hole[i]) remain++; }
        while (remain > 0)
        {
            List<int> ring = new List<int>();
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++)
                {
                    int i = y * W + x;
                    if (known[i]) continue;
                    float b = 0, g = 0, r = 0; int n = 0;
                    for (int dy = -1; dy <= 1; dy++)
                        for (int dx = -1; dx <= 1; dx++)
                        {
                            int xx = x + dx, yy = y + dy;
                            if (xx < 0 || yy < 0 || xx >= W || yy >= H) continue;
                            int q = yy * W + xx;
                            if (!known[q]) continue;
                            b += L.c[q * 3]; g += L.c[q * 3 + 1]; r += L.c[q * 3 + 2]; n++;
                        }
                    if (n > 0) { L.c[i * 3] = b / n; L.c[i * 3 + 1] = g / n; L.c[i * 3 + 2] = r / n; ring.Add(i); }
                }
            if (ring.Count == 0) break;
            foreach (int i in ring) known[i] = true;
            remain -= ring.Count;
        }
    }

    // 두 패치의 색 차이 제곱합 (bound를 넘으면 바로 중단)
    static float PDist(float[] c, int a, int b, int[] offs, float bound)
    {
        float s = 0;
        for (int j = 0; j < offs.Length; j++)
        {
            int pa = (a + offs[j]) * 3, pb = (b + offs[j]) * 3;
            float d0 = c[pa] - c[pb], d1 = c[pa + 1] - c[pb + 1], d2 = c[pa + 2] - c[pb + 2];
            s += d0 * d0 + d1 * d1 + d2 * d2;
            if (s >= bound) return s;
        }
        return s;
    }

    // 한 단계 채우기: (PatchMatch로 비슷한 조각 찾기 → 조각들의 가중 평균으로 투표) 반복
    // initMap: 픽셀별 짝(원본 패치 중심) 초기값, 없으면 null. 반환: 이 단계의 짝 지도
    static int[] EM(Lv L, int hp, int emIters, Random rnd, int[] initMap)
    {
        int W = L.W, H = L.H, N = W * H;
        if (L.okList.Length == 0) return null;
        int ps = 2 * hp + 1;
        int[] offs = new int[ps * ps];
        for (int dy = -hp, j = 0; dy <= hp; dy++)
            for (int dx = -hp; dx <= hp; dx++, j++) offs[j] = dy * W + dx;

        // 대상 패치 중심: 패치가 채울 영역과 겹치는 점
        List<int> tl = new List<int>();
        int[] tIdx = new int[N];
        for (int i = 0; i < N; i++) tIdx[i] = -1;
        for (int y = hp; y < H - hp; y++)
            for (int x = hp; x < W - hp; x++)
            {
                bool hit = false;
                for (int dy = -hp; dy <= hp && !hit; dy++)
                    for (int dx = -hp; dx <= hp; dx++)
                        if (L.hole[(y + dy) * W + x + dx]) { hit = true; break; }
                if (hit) { tIdx[y * W + x] = tl.Count; tl.Add(y * W + x); }
            }
        int T = tl.Count;
        if (T == 0) return null;
        int[] tgt = tl.ToArray();
        int[] nn = new int[T];
        float[] nd = new float[T];
        bool hasInit = initMap != null;
        for (int t = 0; t < T; t++)
        {
            int mm = hasInit ? initMap[tgt[t]] : -1;
            nn[t] = (mm >= 0 && L.ok[mm]) ? mm : L.okList[rnd.Next(L.okList.Length)];
        }

        float[] acc = new float[N * 3];
        float[] ws = new float[N];
        for (int it = 0; it < emIters + (hasInit ? 1 : 0); it++)
        {
            for (int t = 0; t < T; t++) nd[t] = PDist(L.c, tgt[t], nn[t], offs, float.MaxValue);
            // 이어받은 짝이 있으면 첫 회는 탐색 없이 바로 투표 (작은 단계의 구조 유지)
            for (int pass = 0; pass < 2 && !(hasInit && it == 0); pass++)
            {
                bool fwd = (pass % 2 == 0);
                int dir = fwd ? 1 : -1;
                for (int k = 0; k < T; k++)
                {
                    int t = fwd ? k : T - 1 - k;
                    int p = tgt[t], px = p % W, py = p / W;
                    // 전파: 이웃 대상의 짝을 한 칸 옮겨 시도
                    int nx = px - dir, ny = py - dir;
                    if (nx >= 0 && nx < W && tIdx[py * W + nx] >= 0)
                    {
                        int cnd = nn[tIdx[py * W + nx]] + dir;
                        if (cnd >= 0 && cnd < N && L.ok[cnd] && cnd != nn[t])
                        {
                            float d = PDist(L.c, p, cnd, offs, nd[t]);
                            if (d < nd[t]) { nd[t] = d; nn[t] = cnd; }
                        }
                    }
                    if (ny >= 0 && ny < H && tIdx[ny * W + px] >= 0)
                    {
                        int cnd = nn[tIdx[ny * W + px]] + dir * W;
                        if (cnd >= 0 && cnd < N && L.ok[cnd] && cnd != nn[t])
                        {
                            float d = PDist(L.c, p, cnd, offs, nd[t]);
                            if (d < nd[t]) { nd[t] = d; nn[t] = cnd; }
                        }
                    }
                    // 무작위 탐색: 반경을 절반씩 줄이며
                    int bx = nn[t] % W, by = nn[t] / W;
                    for (int rr = Math.Max(W, H); rr >= 1; rr /= 2)
                    {
                        int cx = bx + rnd.Next(-rr, rr + 1), cy = by + rnd.Next(-rr, rr + 1);
                        if (cx < 0 || cy < 0 || cx >= W || cy >= H) continue;
                        int cnd = cy * W + cx;
                        if (!L.ok[cnd]) continue;
                        float d = PDist(L.c, p, cnd, offs, nd[t]);
                        if (d < nd[t]) { nd[t] = d; nn[t] = cnd; bx = cx; by = cy; }
                    }
                }
            }
            // 투표: 각 채울 픽셀 = 자신을 덮는 패치들이 가리키는 색의 가중 평균
            float[] sorted = (float[])nd.Clone();
            Array.Sort(sorted);
            float sig = Math.Max(1f, sorted[(int)(T * 0.75)] / offs.Length);
            Array.Clear(acc, 0, acc.Length); Array.Clear(ws, 0, ws.Length);
            for (int t = 0; t < T; t++)
            {
                float w = (float)Math.Exp(-(nd[t] / offs.Length) / (2 * sig));
                int p = tgt[t], sc = nn[t];
                for (int j = 0; j < offs.Length; j++)
                {
                    int q = p + offs[j];
                    if (!L.hole[q]) continue;
                    int sq = (sc + offs[j]) * 3;
                    acc[q * 3] += w * L.c[sq]; acc[q * 3 + 1] += w * L.c[sq + 1]; acc[q * 3 + 2] += w * L.c[sq + 2];
                    ws[q] += w;
                }
            }
            for (int i = 0; i < N; i++)
                if (L.hole[i] && ws[i] > 0)
                { L.c[i * 3] = acc[i * 3] / ws[i]; L.c[i * 3 + 1] = acc[i * 3 + 1] / ws[i]; L.c[i * 3 + 2] = acc[i * 3 + 2] / ws[i]; }
        }
        int[] map = new int[N];
        for (int i = 0; i < N; i++) map[i] = -1;
        for (int t = 0; t < T; t++) map[tgt[t]] = nn[t];
        return map;
    }

    // 작은 단계의 짝 지도를 2배로 올림
    static int[] UpMap(int[] gm, Lv g, Lv f)
    {
        if (gm == null) return null;
        int[] fm = new int[f.W * f.H];
        for (int y = 0; y < f.H; y++)
            for (int x = 0; x < f.W; x++)
            {
                int gx = Math.Min(g.W - 1, x / 2), gy = Math.Min(g.H - 1, y / 2);
                int mm = gm[gy * g.W + gx];
                fm[y * f.W + x] = -1;
                if (mm < 0) continue;
                int sx = (mm % g.W) * 2 + (x & 1), sy = (mm / g.W) * 2 + (y & 1);
                if (sx < f.W && sy < f.H) fm[y * f.W + x] = sy * f.W + sx;
            }
        return fm;
    }

    // 경계 색 맞춤: 채운 영역에 보정값 h(조화 함수)를 더함
    // 경계에서 h = (바깥 원본 - 채운 값), 안쪽은 Δh = 0 → 질감은 그대로, 밝기 차이만 부드럽게 흡수
    // 세로 방향 밝기 변화 맞춤: 줄마다 (양옆 바깥 평균 - 채운 줄 평균)을 구하고,
    // 그 값의 '줄 사이 변화'만 채운 영역에 더함 (전체 수준 차이는 SeamBlend가 맞춤)
    // → 아래로 갈수록 어두워지는 배경에서 채운 부분만 밝게 뜨는 현상 방지. 가운데 물체처럼 줄마다 비슷한 차이는 건드리지 않음
    const double FlatSd = 6;   // 양옆 색의 표준편차가 이보다 작으면 단색 배경으로 봄

    static void RowMatch(Lv L)
    {
        int W = L.W, H = L.H;
        int x0 = W, x1 = -1, y0 = H, y1 = -1;
        for (int i = 0; i < W * H; i++)
            if (L.hole[i]) { int x = i % W, y = i / W; if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
        if (x1 < 0) return;
        int hh = y1 - y0 + 1;
        int sw = Math.Max(4, hh / 2);   // 양옆에서 잴 폭
        double[,] d = new double[hh, 3];
        bool[] ok = new bool[hh];
        double[] vs = new double[3], vss = new double[3]; long vn = 0;   // 양옆 색의 흩어짐(단색 배경 판별용)
        for (int y = y0; y <= y1; y++)
        {
            double[] ks = new double[3], fs = new double[3]; int kn = 0, fn = 0;
            for (int x = Math.Max(0, x0 - sw); x <= Math.Min(W - 1, x1 + sw); x++)
            {
                int i = y * W + x;
                bool side = x < x0 || x > x1;
                if (side && !L.hole[i])
                {
                    for (int ch = 0; ch < 3; ch++) { double v = L.c[i * 3 + ch]; ks[ch] += v; vs[ch] += v; vss[ch] += v * v; }
                    kn++; vn++;
                }
                else if (!side && L.hole[i]) { for (int ch = 0; ch < 3; ch++) fs[ch] += L.c[i * 3 + ch]; fn++; }
            }
            if (kn == 0 || fn == 0) continue;
            ok[y - y0] = true;
            for (int ch = 0; ch < 3; ch++) d[y - y0, ch] = ks[ch] / kn - fs[ch] / fn;
        }
        if (vn == 0) return;
        // 양옆이 거의 단색(줄 변화 제외한 흩어짐이 작음)이면 줄마다 밝기 수준까지 맞춤
        double sd = 0;
        for (int ch = 0; ch < 3; ch++) { double mu = vs[ch] / vn; sd += Math.Sqrt(Math.Max(0, vss[ch] / vn - mu * mu)); }
        if (sd / 3 < FlatSd)
        {
            // 단색 배경: 만들어 낼 무늬가 없으므로 줄마다 왼쪽·오른쪽 바깥 색을 직선으로 이어 채움
            // (패치 투표는 위쪽의 다른 밝기 줄을 가져와 사각형 모양이 드러나기 쉬움)
            for (int y = y0; y <= y1; y++)
            {
                double[] ls = new double[3], rs = new double[3]; int ln = 0, rn = 0;
                for (int x = Math.Max(0, x0 - sw); x < x0; x++)
                {
                    int i = y * W + x; if (L.hole[i]) continue;
                    for (int ch = 0; ch < 3; ch++) ls[ch] += L.c[i * 3 + ch]; ln++;
                }
                for (int x = x1 + 1; x <= Math.Min(W - 1, x1 + sw); x++)
                {
                    int i = y * W + x; if (L.hole[i]) continue;
                    for (int ch = 0; ch < 3; ch++) rs[ch] += L.c[i * 3 + ch]; rn++;
                }
                if (ln == 0 && rn == 0) continue;
                for (int ch = 0; ch < 3; ch++) { ls[ch] = ln > 0 ? ls[ch] / ln : rs[ch] / rn; rs[ch] = rn > 0 ? rs[ch] / rn : ls[ch]; }
                for (int x = x0; x <= x1; x++)
                {
                    int i = y * W + x; if (!L.hole[i]) continue;
                    double t = (x - x0 + 0.5) / (x1 - x0 + 1);
                    for (int ch = 0; ch < 3; ch++) L.c[i * 3 + ch] = (float)(ls[ch] + (rs[ch] - ls[ch]) * t);
                }
            }
            return;
        }
        // 줄마다 차이에서 평균을 빼 '변화'만 남기고, 위아래 3줄 평균으로 부드럽게
        for (int ch = 0; ch < 3; ch++)
        {
            double sum = 0; int n = 0;
            for (int j = 0; j < hh; j++) if (ok[j]) { sum += d[j, ch]; n++; }
            if (n == 0) return;
            double mean = sum / n;
            double[] sm = new double[hh];
            for (int j = 0; j < hh; j++)
            {
                double a = 0; int c = 0;
                for (int t = Math.Max(0, j - 1); t <= Math.Min(hh - 1, j + 1); t++) if (ok[t]) { a += d[t, ch] - mean; c++; }
                sm[j] = c > 0 ? Math.Max(-30, Math.Min(30, a / c)) : 0;
            }
            for (int y = y0; y <= y1; y++)
                for (int x = x0; x <= x1; x++)
                {
                    int i = y * W + x;
                    if (L.hole[i]) L.c[i * 3 + ch] += (float)sm[y - y0];
                }
        }
    }

    // 경계에서 SeamRing(px) 안쪽까지는 채운 무늬를 따르지 않고 매끈하게 이어 줌
    // (패치 투표가 경계 바로 안쪽에 만든 급한 밝기 차이가 그대로 남는 것 방지)
    const int SeamRing = 3;

    static void SeamBlend(Lv L)
    {
        int W = L.W, H = L.H, N = W * H;
        List<int> hl = new List<int>();
        for (int i = 0; i < N; i++) if (L.hole[i]) hl.Add(i);
        int M = hl.Count;
        if (M == 0) return;
        int[] hs = hl.ToArray();
        // 아는 픽셀에서의 거리(4방향, SeamRing+1까지만)
        int[] dist = new int[N];
        for (int i = 0; i < N; i++) dist[i] = L.hole[i] ? int.MaxValue : 0;
        for (int d = 1; d <= SeamRing; d++)
            foreach (int p in hs)
            {
                if (dist[p] != int.MaxValue) continue;
                int x = p % W, y = p / W;
                if ((x > 0 && dist[p - 1] == d - 1) || (x < W - 1 && dist[p + 1] == d - 1) ||
                    (y > 0 && dist[p - W] == d - 1) || (y < H - 1 && dist[p + W] == d - 1)) dist[p] = d;
            }
        int[] cnt = new int[M];
        float[] B = new float[M * 3];
        int[] nb = new int[M * 4];   // 이웃 채울 픽셀 (없으면 -1)
        for (int m = 0; m < M; m++)
        {
            int p = hs[m], x = p % W, y = p / W;
            int[] qs = { x > 0 ? p - 1 : -1, x < W - 1 ? p + 1 : -1, y > 0 ? p - W : -1, y < H - 1 ? p + W : -1 };
            for (int e = 0; e < 4; e++)
            {
                nb[m * 4 + e] = -1;
                int q = qs[e];
                if (q < 0) continue;      // 영역 밖: 경계 조건 없음
                cnt[m]++;
                if (L.hole[q])
                {
                    nb[m * 4 + e] = q;
                    // 경계 띠 안의 이웃 관계는 무늬(기울기)를 0으로: f_p - f_q = 0 이 되도록 보정
                    if (dist[p] <= SeamRing || dist[q] <= SeamRing)
                        for (int ch = 0; ch < 3; ch++) B[m * 3 + ch] += L.c[q * 3 + ch] - L.c[p * 3 + ch];
                }
                else for (int ch = 0; ch < 3; ch++) B[m * 3 + ch] += L.c[q * 3 + ch] - L.c[p * 3 + ch];
            }
        }
        int[] pos = new int[N];
        for (int m = 0; m < M; m++) pos[hs[m]] = m;
        float[] h = new float[M * 3];
        const float omega = 1.9f;    // SOR 가속
        for (int it = 0; it < 800; it++)
            for (int m = 0; m < M; m++)
            {
                if (cnt[m] == 0) continue;
                for (int ch = 0; ch < 3; ch++)
                {
                    float s = B[m * 3 + ch];
                    for (int e = 0; e < 4; e++) { int q = nb[m * 4 + e]; if (q >= 0) s += h[pos[q] * 3 + ch]; }
                    float v = s / cnt[m];
                    h[m * 3 + ch] += omega * (v - h[m * 3 + ch]);
                }
            }
        for (int m = 0; m < M; m++)
            for (int ch = 0; ch < 3; ch++) L.c[hs[m] * 3 + ch] += h[m * 3 + ch];
    }

    static bool FillEM(byte[] buf, int stride, bool[] fillMask, Rectangle roi, int hp, int levels)
    {
        int W = roi.Width, H = roi.Height;
        float[] c = new float[W * H * 3];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                int k = (roi.Y + y) * stride + (roi.X + x) * 4, i = (y * W + x) * 3;
                c[i] = buf[k]; c[i + 1] = buf[k + 1]; c[i + 2] = buf[k + 2];
            }
        List<Lv> pyr = new List<Lv>();
        pyr.Add(MakeLv(W, H, c, (bool[])fillMask.Clone(), hp));
        if (pyr[0].okList.Length == 0) return false;
        for (int k = 0; k < levels; k++) pyr.Add(Down(pyr[pyr.Count - 1], hp));

        Random rnd = new Random(1234);   // 같은 이미지는 항상 같은 결과
        Lv top = pyr[pyr.Count - 1];
        OnionInit(top);
        int[] map = EM(top, hp, 12, rnd, null);
        for (int k = pyr.Count - 2; k >= 0; k--)
        {
            Lv f = pyr[k], g = pyr[k + 1];
            // 작은 단계 결과를 이중선형 보간으로 올려 초기값으로
            for (int y = 0; y < f.H; y++)
                for (int x = 0; x < f.W; x++)
                {
                    int i = y * f.W + x;
                    if (!f.hole[i]) continue;
                    double gx = Math.Min(g.W - 1.0, Math.Max(0, (x + 0.5) / 2 - 0.5));
                    double gy = Math.Min(g.H - 1.0, Math.Max(0, (y + 0.5) / 2 - 0.5));
                    int x0 = (int)gx, y0 = (int)gy, x1 = Math.Min(g.W - 1, x0 + 1), y1 = Math.Min(g.H - 1, y0 + 1);
                    double fx = gx - x0, fy = gy - y0;
                    for (int ch = 0; ch < 3; ch++)
                    {
                        double v = (g.c[(y0 * g.W + x0) * 3 + ch] * (1 - fx) + g.c[(y0 * g.W + x1) * 3 + ch] * fx) * (1 - fy)
                                 + (g.c[(y1 * g.W + x0) * 3 + ch] * (1 - fx) + g.c[(y1 * g.W + x1) * 3 + ch] * fx) * fy;
                        f.c[i * 3 + ch] = (float)v;
                    }
                }
            map = EM(f, hp, k == 0 ? 5 : 8, rnd, UpMap(map, g, f));
        }
        RowMatch(pyr[0]);
        SeamBlend(pyr[0]);

        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                int i = y * W + x;
                if (!fillMask[i]) continue;
                int k = (roi.Y + y) * stride + (roi.X + x) * 4;
                for (int ch = 0; ch < 3; ch++)
                {
                    float v = c[i * 3 + ch];
                    buf[k + ch] = (byte)(v < 0 ? 0 : (v > 255 ? 255 : (int)(v + 0.5f)));
                }
                buf[k + 3] = 255;
            }
        return true;
    }

    static Bitmap ResizeHQ(Bitmap src, int nw, int nh)
    {
        Bitmap dst = new Bitmap(nw, nh, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(dst))
        using (ImageAttributes ia = new ImageAttributes())
        {
            g.CompositingMode = CompositingMode.SourceCopy;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.SmoothingMode = SmoothingMode.HighQuality;
            ia.SetWrapMode(WrapMode.TileFlipXY);   // 가장자리 어두워짐 방지
            g.DrawImage(src, new Rectangle(0, 0, nw, nh), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, ia);
        }
        return dst;
    }

    static Bitmap To24(Bitmap src)
    {
        return src.Clone(new Rectangle(0, 0, src.Width, src.Height), PixelFormat.Format24bppRgb);
    }

    static void Save(Bitmap bmp, string path, long quality, bool hasAlpha)
    {
        string ext = Path.GetExtension(path).ToLowerInvariant();
        if (ext == ".jpg" || ext == ".jpeg")
        {
            ImageCodecInfo codec = null;
            foreach (ImageCodecInfo ci in ImageCodecInfo.GetImageEncoders())
                if (ci.FormatID == ImageFormat.Jpeg.Guid) codec = ci;
            using (Bitmap rgb = To24(bmp))
            using (EncoderParameters ep = new EncoderParameters(1))
            {
                ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, quality);
                rgb.Save(path, codec, ep);
            }
        }
        else if (ext == ".bmp")
        {
            using (Bitmap rgb = To24(bmp)) rgb.Save(path, ImageFormat.Bmp);
        }
        else
        {
            if (hasAlpha) bmp.Save(path, ImageFormat.Png);
            else using (Bitmap rgb = To24(bmp)) rgb.Save(path, ImageFormat.Png);
        }
    }
}
'@

try {
    Add-Type -TypeDefinition $CsCode -ReferencedAssemblies System.Drawing -Language CSharp
} catch {
    Show-Error ("이미지 처리 모듈을 준비하지 못했습니다.`r`n`r`n" + $_.Exception.Message) -Fatal
}

# ---------------- 화면 부품 (C#, 창을 띄울 때 자동 컴파일) ----------------
$UiCode = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class UiUtil
{
    public static readonly TextFormatFlags Flags = TextFormatFlags.NoPadding | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix;

    public static GraphicsPath Round(RectangleF r, float rad)
    {
        GraphicsPath p = new GraphicsPath();
        float d = Math.Max(0.1f, rad * 2);
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    public static Size Measure(string text, Font f)
    {
        return TextRenderer.MeasureText(text, f, new Size(int.MaxValue, int.MaxValue), Flags);
    }

    // 실제로 그려지는 글자 폭에 가까운 측정 (Graphics를 넘겨야 NoPadding이 적용됨. 위 Measure는 여백이 붙어 넓게 나옴)
    // 위치 계산(가운데 맞춤)에 쓰고, 컨트롤 크기 계산은 기존 Measure를 그대로 씀
    public static Size MeasureExact(Graphics g, string text, Font f)
    {
        return TextRenderer.MeasureText(g, text, f, new Size(int.MaxValue, int.MaxValue), Flags);
    }
}

// 알약 모양 선택 버튼 (같은 Group 안에서 하나만 선택되는 라디오 방식)
public class Chip : Control
{
    bool chk, hover;
    Color swatch = Color.Empty;
    public double S = 1.0;
    public string Group = "";
    public bool HasSwatch = false;
    public event EventHandler CheckedChanged;

    public Chip()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
        Cursor = Cursors.Hand;
        TabStop = true;
    }

    public bool Checked
    {
        get { return chk; }
        set
        {
            if (chk == value) return;
            chk = value;
            Invalidate();
            if (CheckedChanged != null) CheckedChanged(this, EventArgs.Empty);
        }
    }

    public Color Swatch
    {
        get { return swatch; }
        set { swatch = value; Invalidate(); }
    }

    public void Fit()
    {
        using (Font b = new Font(Font, FontStyle.Bold))
        {
            Size ts = UiUtil.Measure(Text, b);
            int padX = (int)Math.Round(14 * S), padY = (int)Math.Round(5 * S);
            int sw = HasSwatch ? (int)Math.Round(20 * S) : 0;
            this.Size = new Size(ts.Width + 2 * padX + sw, ts.Height + 2 * padY);
        }
    }

    protected override void OnClick(EventArgs e)
    {
        base.OnClick(e);
        if (!Enabled || chk) return;
        chk = true;
        Invalidate();
        if (Parent != null && Group.Length > 0)
        {
            foreach (Control c in Parent.Controls)
            {
                Chip o = c as Chip;
                if (o != null && o != this && o.Group == Group) o.Checked = false;
            }
        }
        if (CheckedChanged != null) CheckedChanged(this, EventArgs.Empty);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Space || e.KeyCode == Keys.Enter) { OnClick(EventArgs.Empty); e.Handled = true; }
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnTextChanged(EventArgs e) { Invalidate(); base.OnTextChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        Color fill = Color.White, border = Color.FromArgb(201, 201, 201), text = Color.FromArgb(51, 51, 51);
        if (!Enabled)
        {
            fill = Color.FromArgb(247, 247, 247); border = Color.FromArgb(225, 225, 225); text = Color.FromArgb(160, 160, 160);
            if (chk) { fill = Color.FromArgb(240, 246, 252); border = Color.FromArgb(175, 203, 232); }
        }
        else if (chk) { fill = Color.FromArgb(234, 243, 253); border = Color.FromArgb(0, 103, 192); text = Color.FromArgb(11, 79, 148); }
        else if (hover) { fill = Color.FromArgb(249, 249, 249); border = Color.FromArgb(140, 140, 140); }

        using (GraphicsPath p = UiUtil.Round(r, r.Height / 2f))
        using (SolidBrush b = new SolidBrush(fill))
        using (Pen pen = new Pen(border, chk ? 1.5f : 1f))
        {
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }

        using (Font bf = new Font(Font, FontStyle.Bold))
        {
            Font tf = chk ? bf : Font;
            if (HasSwatch)
            {
                // [색 견본 + 간격 + 글자] 묶음 전체를 칩 가운데에 둠 (칩 폭이 바뀌어도 쏠리지 않게)
                int d = (int)Math.Round(12 * S), gap = (int)Math.Round(7 * S);
                int tw = UiUtil.MeasureExact(g, Text, tf).Width;
                int left = (Width - (d + gap + tw)) / 2;
                Rectangle sr = new Rectangle(left, (Height - d) / 2, d, d);
                using (SolidBrush sb = new SolidBrush(swatch.IsEmpty ? Color.White : swatch))
                using (Pen sp = new Pen(Color.FromArgb(150, 150, 150)))
                {
                    g.FillRectangle(sb, sr);
                    g.DrawRectangle(sp, sr);
                }
                TextRenderer.DrawText(g, Text, tf, new Rectangle(left + d + gap, 0, tw + 2, Height), text,
                    UiUtil.Flags | TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
            }
            else TextRenderer.DrawText(g, Text, tf, new Rectangle(0, 0, Width, Height), text,
                UiUtil.Flags | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }

        if (Focused && ShowFocusCues)
            ControlPaint.DrawFocusRectangle(g, new Rectangle(3, 3, Width - 6, Height - 6));
    }
}

// 켜고 끄는 토글 스위치 (체크박스 대용)
public class ToggleSwitch : Control
{
    bool chk;
    public double S = 1.0;
    public event EventHandler CheckedChanged;

    public ToggleSwitch()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
        Cursor = Cursors.Hand;
        TabStop = true;
    }

    public bool Checked
    {
        get { return chk; }
        set
        {
            if (chk == value) return;
            chk = value;
            Invalidate();
            if (CheckedChanged != null) CheckedChanged(this, EventArgs.Empty);
        }
    }

    public void Fit()
    {
        Size ts = UiUtil.Measure(Text, Font);
        int track = (int)Math.Round(36 * S), gap = (int)Math.Round(8 * S), padY = (int)Math.Round(4 * S);
        this.Size = new Size(track + gap + ts.Width + (int)Math.Round(4 * S), Math.Max((int)Math.Round(20 * S), ts.Height) + 2 * padY);
    }

    protected override void OnClick(EventArgs e)
    {
        base.OnClick(e);
        if (Enabled) Checked = !chk;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Space) { OnClick(EventArgs.Empty); e.Handled = true; }
    }

    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float tw = (float)(36 * S), th = (float)(18 * S);
        float ty = (Height - th) / 2f;
        RectangleF tr = new RectangleF(1f, ty, tw, th);
        Color on = Enabled ? Color.FromArgb(0, 103, 192) : Color.FromArgb(150, 190, 225);
        Color off = Enabled ? Color.FromArgb(150, 150, 150) : Color.FromArgb(205, 205, 205);
        using (GraphicsPath p = UiUtil.Round(tr, th / 2f))
        using (SolidBrush b = new SolidBrush(chk ? on : off))
            g.FillPath(b, p);
        float d = (float)(12 * S), m = (th - d) / 2f;
        float kx = chk ? tr.Right - m - d : tr.X + m;
        using (SolidBrush kb = new SolidBrush(Color.White))
            g.FillEllipse(kb, kx, ty + m, d, d);
        Rectangle txt = new Rectangle((int)(tw + 8 * S), 0, Width - (int)(tw + 8 * S), Height);
        TextRenderer.DrawText(g, Text, Font, txt, Enabled ? Color.FromArgb(27, 27, 27) : Color.FromArgb(150, 150, 150),
            UiUtil.Flags | TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
        if (Focused && ShowFocusCues)
            ControlPaint.DrawFocusRectangle(g, new Rectangle(0, 0, Width, Height));
    }
}

// 둥근 모서리 흰색 카드 (세로로 쌓이는 패널)
public class Card : FlowLayoutPanel
{
    public double S = 1.0;

    public Card()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
        BackColor = Color.White;
        FlowDirection = FlowDirection.TopDown;
        WrapContents = false;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        using (GraphicsPath p = UiUtil.Round(r, (float)(8 * S)))
        using (SolidBrush b = new SolidBrush(BackColor))
        using (Pen pen = new Pen(Color.FromArgb(226, 226, 226)))
        {
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }
    }

    protected override void OnPaint(PaintEventArgs e) { }
}

// 둥근 모서리 흰색 카드 (Dock/Anchor로 배치하는 패널)
public class CardPanel : Panel
{
    public double S = 1.0;

    public CardPanel()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
        BackColor = Color.White;
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        using (GraphicsPath p = UiUtil.Round(r, (float)(8 * S)))
        using (SolidBrush b = new SolidBrush(BackColor))
        using (Pen pen = new Pen(Color.FromArgb(226, 226, 226)))
        {
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }
    }

    protected override void OnPaint(PaintEventArgs e) { }
}

// 둥근 모서리 이미지 상자 (PictureBox Zoom 대체): 어두운 둥근 바탕 위에 비율을 지켜 맞춰 그리고, 둥근 모서리로 자름
public class RoundImageView : Control
{
    public double S = 1.0;
    public Color Fill = Color.FromArgb(45, 45, 45);
    Image img;

    public RoundImageView()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
    }

    // 축소본 캐시: 크기가 같으면 다시 축소하지 않음 (큰 이미지를 매번 고품질 축소하면 크기 조절이 버벅임)
    Bitmap cache; Image cacheSrc; Size cacheSize;

    public Image Image
    {
        get { return img; }
        set { img = value; DropCache(); Invalidate(); }
    }

    void DropCache() { if (cache != null) { cache.Dispose(); cache = null; } cacheSrc = null; }

    protected override void Dispose(bool disposing) { if (disposing) DropCache(); base.Dispose(disposing); }

    Bitmap Scaled(int w, int h)
    {
        if (cache != null && cacheSrc == img && cacheSize.Width == w && cacheSize.Height == h) return cache;
        DropCache();
        cache = new Bitmap(w, h);
        using (Graphics cg = Graphics.FromImage(cache))
        {
            cg.InterpolationMode = InterpolationMode.HighQualityBicubic;   // 이전 PictureBox처럼 부드럽게 (확대·축소 모두)
            cg.PixelOffsetMode = PixelOffsetMode.Half;
            cg.DrawImage(img, new Rectangle(0, 0, w, h));
        }
        cacheSrc = img; cacheSize = new Size(w, h);
        return cache;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        using (GraphicsPath p = UiUtil.Round(r, (float)(8 * S)))
        {
            using (SolidBrush b = new SolidBrush(Fill)) g.FillPath(b, p);
            if (img != null && img.Width > 0 && img.Height > 0)
            {
                int pad = (int)Math.Round(6 * S);
                double k = Math.Min((Width - 2.0 * pad) / img.Width, (Height - 2.0 * pad) / img.Height);
                if (k > 0)
                {
                    int w = (int)(img.Width * k), h = (int)(img.Height * k);
                    Rectangle dst = new Rectangle((Width - w) / 2, (Height - h) / 2, w, h);
                    if (w > 0 && h > 0)
                    {
                        g.SetClip(p);
                        g.DrawImageUnscaled(Scaled(w, h), dst.X, dst.Y);
                        g.ResetClip();
                    }
                }
            }
        }
    }
}

// 둥근 모서리 버튼 (Primary: 파란 바탕·흰 굵은 글씨)
public class RoundButton : Button
{
    bool hover, down;
    public double S = 1.0;
    public bool Primary = false;
    public bool Accent = false;   // 보조 강조(연한 파랑)
    public int MinW = 0;

    public RoundButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
        Cursor = Cursors.Hand;
    }

    public void Fit()
    {
        using (Font f = new Font(Font, Primary || Accent ? FontStyle.Bold : FontStyle.Regular))
        {
            Size ts = UiUtil.Measure(Text, f);
            int w = ts.Width + 2 * (int)Math.Round(18 * S);
            int h = ts.Height + 2 * (int)Math.Round(8 * S);
            this.Size = new Size(Math.Max(w, MinW), h);
        }
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; down = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnTextChanged(EventArgs e) { Invalidate(); base.OnTextChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        Color fill = Color.White, border = Color.FromArgb(201, 201, 201);
        Color text = Color.FromArgb(27, 27, 27);
        if (Primary)
        {
            // 주 버튼: 파란 바탕 + 흰 글씨
            fill = Color.FromArgb(0, 103, 192); border = fill; text = Color.White;
            if (!Enabled) { fill = Color.FromArgb(200, 214, 230); border = fill; text = Color.FromArgb(245, 245, 245); }
            else if (down) { fill = Color.FromArgb(0, 78, 150); border = fill; }
            else if (hover) { fill = Color.FromArgb(0, 90, 170); border = fill; }
        }
        else if (Accent)
        {
            // 보조 강조 버튼(미리보기): 연한 파랑 바탕 + 파란 글씨·테두리
            fill = Color.FromArgb(234, 243, 253); border = Color.FromArgb(0, 103, 192); text = Color.FromArgb(11, 79, 148);
            if (!Enabled) { fill = Color.FromArgb(247, 247, 247); border = Color.FromArgb(225, 225, 225); text = Color.FromArgb(160, 160, 160); }
            else if (down) { fill = Color.FromArgb(205, 225, 247); }
            else if (hover) { fill = Color.FromArgb(220, 235, 251); }
        }
        else if (!Enabled) { fill = Color.FromArgb(247, 247, 247); border = Color.FromArgb(225, 225, 225); text = Color.FromArgb(160, 160, 160); }
        else if (down) { fill = Color.FromArgb(232, 232, 232); }
        else if (hover) { fill = Color.FromArgb(244, 244, 244); border = Color.FromArgb(150, 150, 150); }
        using (GraphicsPath p = UiUtil.Round(r, (float)(6 * S)))
        using (SolidBrush b = new SolidBrush(fill))
        using (Pen pen = new Pen(border, Primary ? 1.5f : 1f))
        {
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }
        using (Font f = new Font(Font, Primary || Accent ? FontStyle.Bold : FontStyle.Regular))
            TextRenderer.DrawText(g, Text, f, new Rectangle(0, 0, Width, Height), text,
                UiUtil.Flags | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        if (Focused && ShowFocusCues)
            ControlPaint.DrawFocusRectangle(g, new Rectangle(4, 4, Width - 8, Height - 8), Primary ? Color.White : text, fill);
    }
}

// 점선 테두리 드롭 영역 (State: 0 대기, 1 드래그 중, 2 처리 중)
public class DropZone : Control
{
    int state;
    public double S = 1.0;

    public DropZone()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
        AllowDrop = true;
    }

    public int State
    {
        get { return state; }
        set { state = value; Invalidate(); }
    }

    protected override void OnTextChanged(EventArgs e) { Invalidate(); base.OnTextChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        Color fill = Color.White, line = Color.FromArgb(154, 163, 173), text = Color.FromArgb(85, 85, 85);
        if (state == 1) { fill = Color.FromArgb(234, 243, 253); line = Color.FromArgb(0, 103, 192); text = Color.FromArgb(11, 79, 148); }
        else if (state == 2) { fill = Color.FromArgb(244, 244, 244); line = Color.FromArgb(190, 190, 190); text = Color.FromArgb(130, 130, 130); }
        float w = (float)(2 * S);
        RectangleF r = new RectangleF(w, w, Width - 2 * w - 1, Height - 2 * w - 1);
        using (GraphicsPath p = UiUtil.Round(r, (float)(10 * S)))
        using (SolidBrush b = new SolidBrush(fill))
        using (Pen pen = new Pen(line, w))
        {
            pen.DashStyle = DashStyle.Dash;
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }
        // 여러 줄 문구도 가운데 정렬 (DrawText의 세로 가운데는 한 줄에서만 되므로 높이를 재서 직접 맞춤)
        TextFormatFlags tf = TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.WordBreak | TextFormatFlags.HorizontalCenter;
        int pad = (int)(16 * S), bw = Math.Max(1, Width - 2 * pad);
        Size ts = TextRenderer.MeasureText(g, Text, Font, new Size(bw, int.MaxValue), tf);
        int ty = Math.Max(0, (Height - ts.Height) / 2);
        TextRenderer.DrawText(g, Text, Font, new Rectangle(pad, ty, bw, ts.Height + 2), text, tf);
    }
}

// 둥근 입력칸: 테두리 없는 TextBox를 둥근 상자 안에 넣음. Items가 있으면 오른쪽 ▾로 목록 선택
public class RoundInput : Control
{
    public double S = 1.0;
    public TextBox Box = new TextBox();
    public List<string> Items = new List<string>();
    bool hover;

    public RoundInput()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
        Box.BorderStyle = BorderStyle.None;
        Box.TextChanged += delegate { OnTextChanged(EventArgs.Empty); };
        Box.GotFocus += delegate { Invalidate(); };
        Box.LostFocus += delegate { Invalidate(); };
        Box.MouseEnter += delegate { hover = true; Invalidate(); };
        Box.MouseLeave += delegate { hover = false; Invalidate(); };
        Controls.Add(Box);
    }

    public override string Text { get { return Box.Text; } set { Box.Text = value; } }
    public override Font Font { get { return base.Font; } set { base.Font = value; Box.Font = value; Layout2(); } }

    int ArrowW { get { return Items.Count > 0 ? (int)Math.Round(22 * S) : 0; } }

    void Layout2()
    {
        int pad = (int)Math.Round(9 * S);
        Box.Width = Math.Max(10, Width - 2 * pad - ArrowW);
        Box.Location = new Point(pad, Math.Max(0, (Height - Box.Height) / 2));
    }

    protected override void OnResize(EventArgs e) { Layout2(); base.OnResize(e); }
    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (!Enabled) return;
        if (Items.Count > 0 && e.X >= Width - ArrowW - (int)Math.Round(6 * S))
        {
            ContextMenuStrip m = new ContextMenuStrip();
            m.Font = Font;
            foreach (string it in Items)
            {
                ToolStripMenuItem mi = new ToolStripMenuItem(it);
                mi.Click += delegate(object s, EventArgs a) { Box.Text = ((ToolStripMenuItem)s).Text; Box.Focus(); Box.SelectAll(); };
                m.Items.Add(mi);
            }
            m.Show(this, new Point(0, Height));
        }
        else Box.Focus();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        Color fill = Color.White, border = Color.FromArgb(201, 201, 201), arrow = Color.FromArgb(90, 90, 90);
        if (!Enabled) { fill = Color.FromArgb(247, 247, 247); border = Color.FromArgb(225, 225, 225); arrow = Color.FromArgb(180, 180, 180); }
        else if (Box.Focused) border = Color.FromArgb(0, 103, 192);
        else if (hover) border = Color.FromArgb(140, 140, 140);
        Box.BackColor = fill;
        Box.ForeColor = Enabled ? Color.FromArgb(27, 27, 27) : Color.FromArgb(160, 160, 160);
        using (GraphicsPath p = UiUtil.Round(r, (float)(6 * S)))
        using (SolidBrush b = new SolidBrush(fill))
        using (Pen pen = new Pen(border, Box.Focused && Enabled ? 1.5f : 1f))
        {
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }
        if (Items.Count > 0)
        {
            float cx = Width - ArrowW / 2f - (float)(5 * S), cy = Height / 2f, a = (float)(4 * S);
            using (Pen pa = new Pen(arrow, (float)(1.5 * S)))
            {
                pa.StartCap = LineCap.Round; pa.EndCap = LineCap.Round;
                g.DrawLines(pa, new PointF[] { new PointF(cx - a, cy - a / 2), new PointF(cx, cy + a / 2), new PointF(cx + a, cy - a / 2) });
            }
        }
    }
}

// 둥근 슬라이드바 (TrackBar 대체): 얇은 둥근 트랙(왼쪽 파랑·오른쪽 회색) + 흰 동그라미 손잡이(파란 테두리)
// 끌기, 트랙 클릭으로 이동, 마우스 휠·←→ 키 1씩, Home/End 최소·최대. Minimum/Maximum/Value/ValueChanged는 TrackBar와 같게
public class RoundSlider : Control
{
    public double S = 1.0;
    int min = 0, max = 100, val = 0;
    bool hover, drag;
    public event EventHandler ValueChanged;

    public RoundSlider()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
        TabStop = true;
        Cursor = Cursors.Hand;
    }

    public int Minimum { get { return min; } set { min = value; if (max < min) max = min; Value = val; Invalidate(); } }
    public int Maximum { get { return max; } set { max = value; if (min > max) min = max; Value = val; Invalidate(); } }
    public int Value
    {
        get { return val; }
        set
        {
            int v = Math.Max(min, Math.Min(max, value));
            if (v == val) return;
            val = v; Invalidate();
            if (ValueChanged != null) ValueChanged(this, EventArgs.Empty);
        }
    }

    float KnobR { get { return (float)((hover || drag ? 8.5 : 7.5) * S); } }
    float Left0 { get { return (float)(9 * S); } }                 // 손잡이가 끝까지 가도 잘리지 않게 양쪽 여백
    float Right0 { get { return Width - (float)(9 * S); } }
    float XOf(int v) { return max == min ? Left0 : Left0 + (Right0 - Left0) * (v - min) / (float)(max - min); }
    int VOf(float x)
    {
        if (Right0 <= Left0) return min;
        double t = (x - Left0) / (Right0 - Left0);
        return (int)Math.Round(min + Math.Max(0, Math.Min(1, t)) * (max - min));
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (!Enabled || e.Button != MouseButtons.Left) return;
        Focus(); drag = true; Capture = true;
        Value = VOf(e.X); Invalidate();
    }
    protected override void OnMouseMove(MouseEventArgs e) { base.OnMouseMove(e); if (drag) Value = VOf(e.X); }
    protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); drag = false; Capture = false; Invalidate(); }
    protected override void OnMouseWheel(MouseEventArgs e)
    {
        base.OnMouseWheel(e);
        if (Enabled) Value = val + (e.Delta > 0 ? 1 : -1);
    }
    protected override bool IsInputKey(Keys k)
    {
        return k == Keys.Left || k == Keys.Right || k == Keys.Up || k == Keys.Down || base.IsInputKey(k);
    }
    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (!Enabled) return;
        if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Down) { Value = val - 1; e.Handled = true; }
        else if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Up) { Value = val + 1; e.Handled = true; }
        else if (e.KeyCode == Keys.Home) { Value = min; e.Handled = true; }
        else if (e.KeyCode == Keys.End) { Value = max; e.Handled = true; }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float cy = Height / 2f, th = (float)(4 * S), x = XOf(val);
        Color accent = Enabled ? (drag ? Color.FromArgb(0, 78, 150) : Color.FromArgb(0, 103, 192)) : Color.FromArgb(170, 196, 222);
        Color rest = Enabled ? Color.FromArgb(214, 214, 214) : Color.FromArgb(230, 230, 230);
        using (Pen pr = new Pen(rest, th)) { pr.StartCap = LineCap.Round; pr.EndCap = LineCap.Round; g.DrawLine(pr, Left0, cy, Right0, cy); }
        if (x > Left0) using (Pen pa = new Pen(accent, th)) { pa.StartCap = LineCap.Round; pa.EndCap = LineCap.Round; g.DrawLine(pa, Left0, cy, x, cy); }
        float r = KnobR;
        using (SolidBrush shadow = new SolidBrush(Color.FromArgb(Enabled ? 40 : 15, 0, 0, 0)))
            g.FillEllipse(shadow, x - r, cy - r + (float)(1 * S), 2 * r, 2 * r);
        using (SolidBrush kb = new SolidBrush(Color.White)) g.FillEllipse(kb, x - r, cy - r, 2 * r, 2 * r);
        using (Pen kp = new Pen(accent, (float)(2 * S))) g.DrawEllipse(kp, x - r, cy - r, 2 * r, 2 * r);
        if (Focused && ShowFocusCues)
            using (Pen fp = new Pen(Color.FromArgb(90, 0, 103, 192), 1f)) { fp.DashStyle = DashStyle.Dot; g.DrawEllipse(fp, x - r - 3, cy - r - 3, 2 * r + 6, 2 * r + 6); }
    }
}

// 숫자 전용 둥근 입력칸 (NumericUpDown 대체): Minimum~Maximum 정수, 값이 바뀌면 ValueChanged
// 입력 중에는 범위 안의 값일 때만 반영하고, 포커스를 잃으면 마지막 올바른 값으로 글자를 정리
public class RoundNumber : RoundInput
{
    public int Minimum = 0, Maximum = 100;
    int val;
    bool setting;
    public event EventHandler ValueChanged;

    public RoundNumber()
    {
        Box.TextChanged += delegate
        {
            if (setting) return;
            int v;
            if (int.TryParse(Box.Text.Trim(), out v) && v >= Minimum && v <= Maximum && v != val)
            {
                val = v;
                if (ValueChanged != null) ValueChanged(this, EventArgs.Empty);
            }
        };
        Box.LostFocus += delegate { Normalize(); };
        Box.KeyDown += delegate(object s, KeyEventArgs e)
        {
            // ↑↓ 키로 1씩 조절
            if (e.KeyCode == Keys.Up) { Value = val + 1; e.Handled = true; }
            else if (e.KeyCode == Keys.Down) { Value = val - 1; e.Handled = true; }
            else if (e.KeyCode == Keys.Enter) Normalize();
        };
    }

    void Normalize()
    {
        setting = true;
        Box.Text = val.ToString();
        setting = false;
    }

    public int Value
    {
        get { return val; }
        set
        {
            int v = Math.Max(Minimum, Math.Min(Maximum, value));
            bool changed = v != val;
            val = v;
            setting = true; Box.Text = v.ToString(); setting = false;
            if (changed && ValueChanged != null) ValueChanged(this, EventArgs.Empty);
        }
    }
}

// 스포이드 아이콘 버튼 (둥근 사각형 안에 스포이드 그림)
public class DropperButton : Button
{
    bool hover, down;
    public double S = 1.0;

    public DropperButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                 | ControlStyles.ResizeRedraw, true);
        Cursor = Cursors.Hand;
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; down = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        Color fill = Color.White, border = Color.FromArgb(201, 201, 201), ink = Color.FromArgb(70, 70, 70);
        if (!Enabled) { fill = Color.FromArgb(247, 247, 247); border = Color.FromArgb(225, 225, 225); ink = Color.FromArgb(180, 180, 180); }
        else if (down) { fill = Color.FromArgb(232, 232, 232); }
        else if (hover) { fill = Color.FromArgb(234, 243, 253); border = Color.FromArgb(0, 103, 192); ink = Color.FromArgb(0, 103, 192); }
        using (GraphicsPath p = UiUtil.Round(r, (float)(6 * S)))
        using (SolidBrush b = new SolidBrush(fill))
        using (Pen pen = new Pen(border, 1f))
        {
            g.FillPath(b, p);
            g.DrawPath(pen, p);
        }
        // 스포이드: 오른쪽 위 고무 머리 → 왼쪽 아래 유리관·끝
        float h = Math.Min(Width, Height), ox = (Width - h) / 2f, oy = (Height - h) / 2f;
        Func<float, float, PointF> P = delegate(float x, float y) { return new PointF(ox + x * h, oy + y * h); };
        using (Pen bulb = new Pen(ink, 0.17f * h))
        using (Pen collar = new Pen(ink, 0.07f * h))
        using (Pen tube = new Pen(ink, 0.085f * h))
        using (Pen tip = new Pen(ink, 0.045f * h))
        {
            bulb.StartCap = LineCap.Round; bulb.EndCap = LineCap.Round;
            tube.StartCap = LineCap.Round; tube.EndCap = LineCap.Flat;
            tip.EndCap = LineCap.Round;
            g.DrawLine(bulb, P(0.62f, 0.38f), P(0.70f, 0.30f));          // 고무 머리
            g.DrawLine(collar, P(0.50f, 0.36f), P(0.64f, 0.50f));        // 머리 아래 고리
            g.DrawLine(tube, P(0.56f, 0.44f), P(0.33f, 0.67f));          // 유리관
            g.DrawLine(tip, P(0.33f, 0.67f), P(0.25f, 0.75f));           // 끝
        }
    }
}

// 스포이드: 화면을 찍어 전체 화면 창에 띄우고, 클릭한 곳의 색을 고름 (Esc·오른쪽 클릭: 취소)
public static class ScreenPicker
{
    class PickForm : Form
    {
        public Bitmap Shot;
        public Rectangle Virt;
        public Color Picked = Color.Empty;
        Point mouse = new Point(-1000, -1000);
        public double S = 1.0;

        public PickForm()
        {
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = false; TopMost = true; KeyPreview = true;
            Cursor = Cursors.Cross;
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
        }

        // 확대경이 차지하는 영역 (커서 오른쪽 아래, 화면 끝이면 반대쪽)
        Rectangle MagRect(Point m)
        {
            int n = 11, z = (int)Math.Round(9 * S), sz = n * z, pad = (int)Math.Round(16 * S), th = (int)Math.Round(24 * S);
            int bx = m.X + pad, by = m.Y + pad;
            if (bx + sz > Width) bx = m.X - pad - sz;
            if (by + sz + th > Height) by = m.Y - pad - sz - th;
            return new Rectangle(bx - 4, by - 4, sz + 8, sz + th + 8);
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            // 화면 전체 대신 확대경 자리(이전·새 위치)만 다시 그림
            Rectangle old = MagRect(mouse);
            mouse = e.Location;
            Invalidate(old); Invalidate(MagRect(mouse));
            base.OnMouseMove(e);
        }
        protected override void OnKeyDown(KeyEventArgs e) { if (e.KeyCode == Keys.Escape) Close(); base.OnKeyDown(e); }
        protected override void OnMouseDown(MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left && e.X >= 0 && e.Y >= 0 && e.X < Shot.Width && e.Y < Shot.Height)
            { Picked = Shot.GetPixel(e.X, e.Y); DialogResult = DialogResult.OK; }
            Close();
        }

        // 안내 팝업을 띄울 모니터 영역 (창 좌표). 마우스가 있는 모니터 위쪽 가운데
        public Rectangle HintScreen;
        public string Hint = "스포이드: 색을 가져올 곳을 클릭하세요    ·    취소: Esc 키 또는 마우스 오른쪽 클릭";

        void DrawHint(Graphics g)
        {
            if (HintScreen.Width <= 0) return;
            using (Font hf = new Font(Font.FontFamily, Font.Size * 1.1f, FontStyle.Bold))
            {
                Size ts = TextRenderer.MeasureText(g, Hint, hf);
                int px = (int)Math.Round(18 * S), py = (int)Math.Round(10 * S);
                Rectangle box = new Rectangle(HintScreen.X + (HintScreen.Width - ts.Width) / 2 - px,
                                              HintScreen.Y + (int)Math.Round(24 * S), ts.Width + 2 * px, ts.Height + 2 * py);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath p = UiUtil.Round(new RectangleF(box.X, box.Y, box.Width, box.Height), (float)(8 * S)))
                using (SolidBrush b = new SolidBrush(Color.FromArgb(225, 32, 32, 32)))
                using (Pen pen = new Pen(Color.FromArgb(120, 255, 255, 255), 1f))
                {
                    g.FillPath(b, p);
                    g.DrawPath(pen, p);
                }
                g.SmoothingMode = SmoothingMode.None;
                TextRenderer.DrawText(g, Hint, hf, new Point(box.X + px, box.Y + py), Color.White);
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            Rectangle clip = Rectangle.Intersect(e.ClipRectangle, new Rectangle(0, 0, Shot.Width, Shot.Height));
            if (clip.Width > 0 && clip.Height > 0) g.DrawImage(Shot, clip, clip, GraphicsUnit.Pixel);
            DrawHint(g);
            if (mouse.X < 0 || mouse.X >= Shot.Width || mouse.Y < 0 || mouse.Y >= Shot.Height) return;
            // 커서 옆 확대경: 주변 11x11 픽셀 확대 + 가운데 칸 표시 + 색 값
            int n = 11, z = (int)Math.Round(9 * S), sz = n * z, pad = (int)Math.Round(16 * S);
            int bx = mouse.X + pad, by = mouse.Y + pad;
            int th = (int)Math.Round(24 * S);
            if (bx + sz > Width) bx = mouse.X - pad - sz;
            if (by + sz + th > Height) by = mouse.Y - pad - sz - th;
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.FillRectangle(Brushes.Black, bx - 2, by - 2, sz + 4, sz + th + 4);
            g.DrawImage(Shot, new Rectangle(bx, by, sz, sz), new Rectangle(mouse.X - n / 2, mouse.Y - n / 2, n, n), GraphicsUnit.Pixel);
            using (Pen p = new Pen(Color.White, 2f)) g.DrawRectangle(p, bx + (n / 2) * z, by + (n / 2) * z, z, z);
            Color c = Shot.GetPixel(mouse.X, mouse.Y);
            using (SolidBrush sw = new SolidBrush(c)) g.FillRectangle(sw, bx + 2, by + sz + 4, th - 6, th - 6);
            string hex = string.Format("#{0:X2}{1:X2}{2:X2}", c.R, c.G, c.B);
            TextRenderer.DrawText(g, hex, Font, new Point(bx + th + 2, by + sz + 4), Color.White);
        }
    }

    // 반환: 고른 색이 있으면 true
    public static bool Pick(IWin32Window owner, double s, Font font, out Color color)
    {
        color = Color.Empty;
        Rectangle v = SystemInformation.VirtualScreen;
        using (Bitmap shot = new Bitmap(v.Width, v.Height, PixelFormat.Format32bppArgb))
        {
            using (Graphics g = Graphics.FromImage(shot)) g.CopyFromScreen(v.Location, Point.Empty, v.Size);
            using (PickForm f = new PickForm())
            {
                f.Shot = shot; f.Virt = v; f.S = s; f.Font = font;
                f.Bounds = v;
                Rectangle sb = Screen.FromPoint(Cursor.Position).Bounds;
                f.HintScreen = new Rectangle(sb.X - v.X, sb.Y - v.Y, sb.Width, sb.Height);
                if (f.ShowDialog(owner) == DialogResult.OK) { color = f.Picked; return true; }
            }
        }
        return false;
    }
}

// 윈도우 탐색기 스타일 폴더 선택 창 (IFileOpenDialog)
public static class FolderPicker
{
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    class FileOpenDialogCom { }

    [ComImport, Guid("d57c7288-d4ad-4768-be02-9d969532d960"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileOpenDialog
    {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
        void AddPlace(IShellItem psi, int fdap);
        void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string pszDefaultExtension);
        void Close(int hr);
        void SetClientGuid(ref Guid guid);
        void ClearClientData();
        void SetFilter(IntPtr pFilter);
        void GetResults(out IntPtr ppenum);
        void GetSelectedItems(out IntPtr ppsai);
    }

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem
    {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr pbc, ref Guid riid, out IShellItem item);

    // 선택한 폴더 경로, 취소하면 null
    public static string Pick(IntPtr owner, string title, string initial)
    {
        IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
        try
        {
            uint opts;
            dlg.GetOptions(out opts);
            dlg.SetOptions(opts | 0x20 | 0x40 | 0x800);   // 폴더 선택 | 파일 시스템만 | 경로 존재
            if (!string.IsNullOrEmpty(title)) dlg.SetTitle(title);
            if (!string.IsNullOrEmpty(initial) && Directory.Exists(initial))
            {
                Guid iid = new Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe");
                IShellItem si;
                SHCreateItemFromParsingName(initial, IntPtr.Zero, ref iid, out si);
                dlg.SetFolder(si);
            }
            int hr = dlg.Show(owner);
            if (hr == unchecked((int)0x800704C7)) return null;   // 사용자가 취소
            if (hr != 0) Marshal.ThrowExceptionForHR(hr);
            IShellItem res;
            dlg.GetResult(out res);
            string path;
            res.GetDisplayName(0x80058000, out path);          // 파일 시스템 경로
            return path;
        }
        finally { Marshal.ReleaseComObject(dlg); }
    }
}
'@

# ---------------- 설정 저장/불러오기 ----------------
function Copy-Opts($src) {
    $n = [ordered]@{}
    foreach ($k in @($src.Keys)) {
        $v = $src[$k]
        if ($v -is [array]) { $v = @($v) }
        $n[$k] = $v
    }
    return $n
}

function Get-Num($v, [double]$def, [double]$min, [double]$max) {
    $d = 0.0
    if (-not [double]::TryParse(([string]$v), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { $d = $def }
    if ($d -lt $min) { $d = $min }
    if ($d -gt $max) { $d = $max }
    return $d
}

function Load-Opts {
    if (-not (Test-Path -LiteralPath $SettingsFile)) { return $null }
    try {
        $j = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $o = Copy-Opts $Defaults
        $names = @($j.PSObject.Properties | ForEach-Object { $_.Name })
        foreach ($k in @($o.Keys)) { if ($names -contains $k) { $o[$k] = $j.$k } }
        # 이전 버전 설정(crop_box: 왼쪽·위·오른쪽·아래 좌표 비율 0~1)을 '잘라낼 양(%)'으로 변환
        if (($names -contains 'crop_box') -and -not ($names -contains 'crop_margin')) {
            $cb = @($j.crop_box)
            if ($cb.Count -eq 4) {
                $o['crop_unit']   = 'percent'
                $o['crop_margin'] = @(([double]$cb[0] * 100), ([double]$cb[1] * 100), ((1 - [double]$cb[2]) * 100), ((1 - [double]$cb[3]) * 100))
            }
        }
        # 이전 버전 설정은 리사이즈 단위가 없고 가로 px만 있었음
        if (($names -contains 'resize_width') -and -not ($names -contains 'resize_unit')) { $o['resize_unit'] = 'px' }
        $o['mask']           = [bool]$o['mask']
        $o['legacy_uid']     = [bool]$o['legacy_uid']
        $o['resize']         = [bool]$o['resize']
        $o['out_custom']     = [bool]$o['out_custom']
        $o['out_dir']        = [string]$o['out_dir']
        $o['keep_structure'] = [bool]$o['keep_structure']
        $o['crop_pillar']    = [bool]$o['crop_pillar']
        $o['last_out']       = [string]$o['last_out']
        $o['blur_radius']    = [int](Get-Num $o['blur_radius'] 14 $StrengthMin $StrengthMax)
        $o['pixel_block']    = [int](Get-Num $o['pixel_block'] 14 $StrengthMin $StrengthMax)
        $o['pixel_harden']   = [bool]$o['pixel_harden']
        $o['jpg_quality']    = [int](Get-Num $o['jpg_quality'] 95 1 100)
        $o['resize_percent'] = (Get-Num $o['resize_percent'] 50 1 100)
        $o['resize_width']   = [int](Get-Num $o['resize_width'] 1920 16 100000)
        if (([string]$o['fill_color']) -notmatch '^#[0-9A-Fa-f]{6}$') { $o['fill_color'] = $Defaults['fill_color'] }
        $m = @($o['crop_margin'])
        if ($m.Count -ne 4) { $m = @(0, 0, 0, 0) }
        $o['crop_margin'] = [double[]]@($m | ForEach-Object { Get-Num $_ 0 0 1000000 })
        if (-not $MaskModes.Contains([string]$o['mask_mode'])) { $o['mask_mode'] = $Defaults['mask_mode'] }
        if (-not $CropModes.Contains([string]$o['crop']))      { $o['crop'] = 'none' }
        if (-not $Units.Contains([string]$o['crop_unit']))     { $o['crop_unit'] = 'percent' }
        if (-not $Units.Contains([string]$o['resize_unit']))   { $o['resize_unit'] = 'percent' }
        if (-not $Formats.Contains([string]$o['format']))      { $o['format'] = 'original' }
        return $o
    } catch { return $null }
}

function Save-Opts($o) {
    try { ($o | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 } catch {}
}

function Use-CustomOut($o) {
    return [bool]($o['out_custom'] -and ([string]$o['out_dir']).Trim())
}

function Use-Structure($o) {
    return [bool]((Use-CustomOut $o) -and $o['keep_structure'])
}

function Get-Desc($o) {
    $l = New-Object System.Collections.Generic.List[string]
    if ($o['mask']) {
        $mm = [string]$o['mask_mode']
        $extra = switch ($mm) { 'blur' { ' ' + $o['blur_radius'] } 'pixelate' { ' ' + $o['pixel_block'] + $(if ($o['pixel_harden']) { ' 강화' } else { '' }) } 'fill' { ' ' + $o['fill_color'] } default { '' } }
        $l.Add('가리기: ' + $MaskModes[$mm] + $extra + $(if ($o['legacy_uid']) { ' (2.2 버전까지 위치)' } else { '' }))
    } else { $l.Add('가리기: 안 함') }
    if ($o['crop'] -eq 'custom') {
        $u = if ($o['crop_unit'] -eq 'px') { ' px' } else { '%' }
        $l.Add('크롭: 자를 양(좌·상·우·하) ' + ((@($o['crop_margin']) | ForEach-Object { '{0:g}' -f $_ }) -join ', ') + $u)
    } else { $l.Add('크롭: ' + $CropModes[[string]$o['crop']] + $(if (($o['crop'] -eq 'letterbox') -and $o['crop_pillar']) { ' (좌우 포함)' } else { '' })) }
    if ($o['resize']) {
        if ($o['resize_unit'] -eq 'px') { $l.Add('리사이즈: 가로 ' + $o['resize_width'] + 'px') }
        else { $l.Add('리사이즈: ' + ('{0:g}' -f $o['resize_percent']) + '%') }
    } else { $l.Add('리사이즈: 안 함') }
    $fm = 'PNG'
    $fmt = [string]$o['format']
    if ($fmt -eq 'original') { $fm = '원본 유지' } elseif ($fmt -eq 'jpg') { $fm = 'JPG ' + $o['jpg_quality'] + '%' }
    $l.Add('포맷: ' + $fm)
    if (Use-CustomOut $o) {
        $l.Add('저장: ' + ([string]$o['out_dir']).Trim() + $(if ($o['keep_structure']) { ' (원본 폴더 구조 유지, 하위 폴더 포함)' } else { '' }))
    } else { $l.Add("저장: 원본 폴더\$OutDirName") }
    return ,$l.ToArray()
}

# ---------------- 일괄 처리 ----------------
function Write-Log([string]$m) {
    if ($script:LogBox) {
        $script:LogBox.AppendText($m + "`r`n")
        [System.Windows.Forms.Application]::DoEvents()
    } else {
        Write-Host $m
        if ($script:DropLog) { $script:DropLog.Add($m.Trim()) }
    }
}

function Test-Under([string]$path, [string]$dir) {
    if (-not $dir) { return $false }
    return $path.StartsWith(($dir.TrimEnd('\') + '\'), [System.StringComparison]::OrdinalIgnoreCase)
}

# 결과 폴더 아래에 만들 하위 폴더 이름 (같은 이름의 서로 다른 폴더는 _2, _3 …로 구분)
function Get-GroupName([string]$root, $names, $used) {
    $key = $root.TrimEnd('\').ToLowerInvariant()
    if ($names.ContainsKey($key)) { return $names[$key] }
    $base = [System.IO.Path]::GetFileName($root.TrimEnd('\'))
    if (-not $base) { $base = $root.TrimEnd('\', '/', ':') -replace '[\\/:]', '_' }
    if (-not $base) { $base = 'root' }
    $n = $base; $k = 2
    while ($used.Contains($n)) { $n = $base + '_' + $k; $k++ }
    [void]$used.Add($n)
    $names[$key] = $n
    return $n
}

# 처리 대상 목록. File: 파일, Sub: 지정 결과 폴더 아래 하위 경로 ('원본 폴더 구조 유지'일 때만 사용)
function Get-Jobs($paths, $o) {
    $jobs = New-Object System.Collections.Generic.List[object]
    $keep = Use-Structure $o
    $outDir = ''
    if (Use-CustomOut $o) { $outDir = ([string]$o['out_dir']).Trim() }
    $seen  = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $used  = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $names = @{}
    foreach ($p in $paths) {
        if ([System.IO.Directory]::Exists($p)) {
            if ($keep) {
                # 하위 폴더까지 모두 처리 (지정 결과 폴더·'Result'(이전 'masked') 폴더 안 파일은 제외)
                $root  = [System.IO.Path]::GetFullPath($p).TrimEnd('\')
                $group = Get-GroupName $root $names $used
                $all = @(Get-ChildItem -LiteralPath $p -File -Recurse -ErrorAction SilentlyContinue |
                    Where-Object { $Exts -contains $_.Extension.ToLower() } | Sort-Object FullName)
                foreach ($fi in $all) {
                    if (Test-Under $fi.FullName $outDir) { continue }
                    $rel = $fi.DirectoryName.Substring($root.Length).Trim('\')
                    $skip = $false
                    foreach ($seg in ($rel -split '\\')) { if ($seg -and (($seg -ieq $OutDirName) -or ($OldOutDirNames -contains $seg))) { $skip = $true } }
                    if ($skip) { continue }
                    if (-not $seen.Add($fi.FullName)) { continue }
                    $sub = $group
                    if ($rel) { $sub = $group + '\' + $rel }
                    $jobs.Add([pscustomobject]@{ File = $fi; Sub = $sub })
                }
            } else {
                $all = @(Get-ChildItem -LiteralPath $p -File |
                    Where-Object { $Exts -contains $_.Extension.ToLower() } | Sort-Object Name)
                foreach ($fi in $all) {
                    if (-not $seen.Add($fi.FullName)) { continue }
                    $jobs.Add([pscustomobject]@{ File = $fi; Sub = '' })
                }
            }
        } elseif ([System.IO.File]::Exists($p)) {
            $fi = New-Object System.IO.FileInfo -ArgumentList $p
            if (($Exts -contains $fi.Extension.ToLower()) -and $seen.Add($fi.FullName)) {
                $sub = ''
                if ($keep) { $sub = Get-GroupName ([string]$fi.DirectoryName) $names $used }
                $jobs.Add([pscustomobject]@{ File = $fi; Sub = $sub })
            }
        }
    }
    return ,$jobs.ToArray()
}

function New-CsOpts($o) {
    $c = New-Object UidOpts
    $c.Mask         = [bool]$o['mask']
    $c.MaskMode     = [string]$o['mask_mode']
    $c.DeskRight    = [double[]]$UidDesktopRight
    $c.DeskBottom   = [double[]]$UidDesktopBottom
    $c.MobRight     = [double[]]$UidMobileRight
    $c.MobBottom    = [double[]]$UidMobileBottom
    $c.CineRight    = [double[]]$UidCineRight
    $c.CineBottom   = [double[]]$UidCineBottom
    $c.DeskRatioMin = [double]$DesktopRatio[0]
    $c.DeskRatioMax = [double]$DesktopRatio[1]
    $c.LegacyRight  = [double[]]$UidLegacyRight
    $c.LegacyUid    = [bool]$o['legacy_uid']
    $c.UltraRatioMin = [double]$UltraRatioMin
    $c.PixelBlock   = [int]$o['pixel_block']
    $c.MosaicPreBlur = if ($o['pixel_harden']) { [double]$MosaicHarden } else { 0.0 }
    $c.BlurRadius   = [double]$o['blur_radius']
    $c.ScaleStrength = [bool]$ScaleStrength
    $hex = [string]$o['fill_color']
    $c.FillR = [Convert]::ToInt32($hex.Substring(1, 2), 16)
    $c.FillG = [Convert]::ToInt32($hex.Substring(3, 2), 16)
    $c.FillB = [Convert]::ToInt32($hex.Substring(5, 2), 16)
    $c.Crop         = [string]$o['crop']
    $c.CropPillar   = [bool]$o['crop_pillar']
    $c.CropUnit     = [string]$o['crop_unit']
    $c.CropMargin   = [double[]]@($o['crop_margin'])
    $c.Resize       = [bool]$o['resize']
    $c.ResizeUnit   = [string]$o['resize_unit']
    $c.ResizePercent = [double]$o['resize_percent']
    $c.ResizeWidth  = [int]$o['resize_width']
    $c.JpgQuality   = [long]$o['jpg_quality']
    $c.LbBand       = [double]$LetterboxBand
    $c.LbMaxBright  = [double]$LetterboxMaxBright
    $c.LbMinRatio   = [double]$LetterboxMinRatio
    $c.Preview      = [bool]$Preview
    return $c
}

function Convert-Notes([string]$tokens) {
    $out = foreach ($t in ($tokens -split ',')) {
        switch -Regex ($t) {
            '^cine$'   { '시네마틱' }
            '^ultra$'  { '울트라와이드' }
            '^pillar$' { '좌우 띠 제거' }
            '^normal$' { '일반' }
            '^mobile$' { '휴대폰' }
            '^lb$'     { '띠 제거' }
            '^crop$'   { '크롭' }
            '^cropskip$' { '크롭 건너뜀(범위 초과)' }
            '^inpaintfb$' { '이미지가 작아 채우기 대신 블러' }
            '^w(\d+)$' { $Matches[1] + 'px' }
        }
    }
    return (@($out) -join ', ')
}

# 파일명 끝에 작업 일시를 붙이고, 그래도 겹치면 _2, _3 …을 덧붙임
function Get-OutputPath([string]$outDir, [string]$stem, [string]$ext) {
    $base = $stem
    if ($AddTimestamp) { $base = $stem + '_' + (Get-Date -Format $TimestampFormat) }
    $out = [System.IO.Path]::Combine($outDir, $base + $ext)
    $k = 2
    while ([System.IO.File]::Exists($out)) {
        $out = [System.IO.Path]::Combine($outDir, $base + '_' + $k + $ext)
        $k++
    }
    return $out
}

function Invoke-Batch($paths, $o) {
    $jobs = Get-Jobs $paths $o
    if ($jobs.Count -eq 0) {
        Write-Log '처리할 이미지가 없습니다. (지원 형식: png, jpg, jpeg, bmp)'
        return
    }
    $cs = New-CsOpts $o
    $n = $jobs.Count; $i = 0; $ok = 0
    foreach ($job in $jobs) {
        $f = $job.File
        $i++
        try {
            $ext = if ($o['format'] -eq 'original') { $f.Extension.ToLower() } else { '.' + $o['format'] }
            if (Use-CustomOut $o) {
                $outDir = ([string]$o['out_dir']).Trim()
                if ($job.Sub) { $outDir = [System.IO.Path]::Combine($outDir, [string]$job.Sub) }
            } else { $outDir = [System.IO.Path]::Combine($f.DirectoryName, $OutDirName) }
            [void][System.IO.Directory]::CreateDirectory($outDir)
            $out = Get-OutputPath $outDir $f.BaseName $ext
            $note = Convert-Notes ([UidImg]::Process($f.FullName, $out, $cs))
            $ok++
            if ($job.Sub) { $shown = [string]$job.Sub + '\' + (Split-Path -Leaf $out) }
            else { $shown = (Split-Path -Leaf $outDir) + '\' + (Split-Path -Leaf $out) }
            Write-Log ('[{0}/{1}] OK  {2} ({3}) -> {4}' -f $i, $n, $f.Name, $note, $shown)
        } catch {
            $e = $_.Exception
            while ($e.InnerException) { $e = $e.InnerException }
            Write-Log ('[{0}/{1}] 실패  {2}: {3}' -f $i, $n, $f.Name, $e.Message)
        }
    }
    Write-Log ("완료: {0}/{1}장`r`n" -f $ok, $n)
}

# ---------------- GUI 도우미 ----------------
function P([double]$v) { return [int][Math]::Round($v * $script:Scale) }

function New-Pad([int]$l, [int]$t = -1, [int]$r = -1, [int]$b = -1) {
    if ($t -lt 0) { return New-Object System.Windows.Forms.Padding -ArgumentList $l }
    return New-Object System.Windows.Forms.Padding -ArgumentList $l, $t, $r, $b
}

function New-Size([int]$w, [int]$h) { return New-Object System.Drawing.Size -ArgumentList $w, $h }
function New-Rgb([int]$r, [int]$g, [int]$b) { return [System.Drawing.Color]::FromArgb($r, $g, $b) }

# 카드 폭 / 카드 안쪽 폭
function Get-CardW  { return (P 520) }
function Get-InnerW { return ((P 520) - 2 * (P 16)) }

function New-Flow([string]$dir = 'LeftToRight', [bool]$wrap = $false) {
    $p = New-Object System.Windows.Forms.FlowLayoutPanel
    $p.FlowDirection = $dir
    $p.WrapContents  = $wrap
    $p.AutoSize      = $true
    $p.AutoSizeMode  = 'GrowAndShrink'
    $p.Margin        = New-Pad 0
    if ($wrap) { $p.MaximumSize = New-Size (Get-InnerW) 0 }
    return $p
}

function New-Label([string]$text) {
    $c = New-Object System.Windows.Forms.Label
    $c.Text = $text; $c.AutoSize = $true; $c.Anchor = 'Left'
    $c.Margin = New-Pad 0 (P 6.6) (P 6) (P 3.4)   # 글꼴이 위로 붙어 그려져 옆 칩 글자와 높이가 맞도록 위 여백을 조금 더
    return $c
}

# 설명 글: $warn 이면 주의 색
function New-Hint([string]$text, [bool]$warn = $false) {
    $c = New-Object System.Windows.Forms.Label
    $c.Text = $text; $c.AutoSize = $true
    $c.Font = $script:FontSmall
    $c.MaximumSize = New-Size (Get-InnerW) 0
    $c.ForeColor = if ($warn) { New-Rgb 200 40 40 } else { New-Rgb 119 119 119 }
    $c.Margin = New-Pad 0 (P 2) 0 0
    return $c
}

function New-Chip([string]$text, [bool]$checked, [string]$group) {
    $c = New-Object Chip
    $c.S = $script:Scale; $c.Font = $script:Font
    $c.Text = $text; $c.Group = $group
    $c.Checked = $checked
    $c.Fit()
    $c.Anchor = 'Left'   # 같은 줄의 글자·입력칸과 세로 가운데 정렬
    $c.Margin = New-Pad (P 2) (P 3) (P 4) (P 3)
    return $c
}

function New-Toggle([string]$text, [bool]$on) {
    $c = New-Object ToggleSwitch
    $c.S = $script:Scale; $c.Font = $script:Font
    $c.Text = $text
    $c.Checked = $on
    $c.Fit()
    return $c
}

# 옵션 줄: 왼쪽에 토글+이름, 그 아래 설명을 이름 글자 시작 위치에 맞춰 들여씀
# 반환: @{ Box = 묶음(카드에 추가); Toggle = 토글 }
function New-OptionToggle([string]$text, [bool]$on, [string]$desc) {
    $box = New-Flow 'TopDown'
    $box.Margin = New-Pad 0 (P 8) 0 0
    $tg = New-Toggle $text $on
    $tg.Margin = New-Pad 0 0 0 0
    $box.Controls.Add($tg)
    # ToggleSwitch는 이름 글자를 (36+8)*S 위치부터 그림 → 설명도 같은 위치에서 시작
    $indent = [int](44 * $script:Scale)
    $h = New-Hint $desc
    $h.Margin = New-Pad ($indent - (P 2)) (P 1) 0 0   # 라벨은 글자 앞에 약 2px 기본 여백이 있어 그만큼 당김
    $h.MaximumSize = New-Size ((Get-InnerW) - $indent) 0
    $box.Controls.Add($h)
    return @{ Box = $box; Toggle = $tg; Hint = $h }
}

function New-Button([string]$text, [bool]$primary = $false, [int]$minW = 84, [switch]$Accent) {
    $c = New-Object RoundButton
    $c.S = $script:Scale; $c.Font = $script:Font
    $c.Text = $text; $c.Primary = $primary; $c.Accent = [bool]$Accent
    $c.MinW = P $minW
    $c.Fit()
    $c.Anchor = 'Left'
    $c.Margin = New-Pad (P 4) (P 4) (P 4) (P 4)
    return $c
}

# 글자 폭(px, 기본 글꼴)
function Measure-UiText([string]$text) {
    return [System.Windows.Forms.TextRenderer]::MeasureText($text, $script:Font).Width
}

# 칩(알약 버튼) 높이: 입력칸·작은 버튼을 같은 줄에 둘 때 높이를 맞춤
function Get-ChipH {
    if (-not $script:ChipH) { $c = New-Chip 'A' $false 'tmp'; $script:ChipH = $c.Height; $c.Dispose() }
    return $script:ChipH
}

# 둥근 입력칸 ($items가 있으면 ▾ 목록 선택)
function New-Input([double]$width, [string]$text, $items = $null) {
    $t = New-Object RoundInput
    $t.S = $script:Scale; $t.Font = $script:Font
    if ($items) { foreach ($i in $items) { $t.Items.Add([string]$i) } }
    $t.Size = New-Size (P $width) (Get-ChipH)
    $t.Anchor = 'Left'
    $t.Margin = New-Pad (P 2) (P 3) (P 8) (P 3)
    $t.Text = $text
    return $t
}

function New-LinkLabel([string]$text) {
    $c = New-Object System.Windows.Forms.Label
    $c.Text = $text; $c.AutoSize = $true; $c.Anchor = 'Left'
    $c.Font = $script:FontSmall
    $c.ForeColor = New-Rgb 0 103 192
    $c.Cursor = [System.Windows.Forms.Cursors]::Hand
    $c.Margin = New-Pad (P 6) (P 6.6) 0 (P 3.4)
    return $c
}

# 카드: 폭 고정, 높이는 내용에 맞춤
function New-Card {
    $c = New-Object Card
    $c.S = $script:Scale
    $w = Get-CardW
    $c.MinimumSize = New-Size $w 0
    $c.MaximumSize = New-Size $w 0
    $c.Padding = New-Pad (P 16) (P 12) (P 16) (P 14)
    $c.Margin  = New-Pad 0 0 0 (P 10)
    return $c
}

# 카드 제목줄: 왼쪽 제목, 오른쪽 토글(선택)
function New-Header([string]$title, $toggle = $null) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Size (Get-InnerW) (P 30)
    $p.Margin = New-Pad 0 0 0 (P 6)
    if ($toggle) { $toggle.Dock = 'Right'; $p.Controls.Add($toggle) }
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $title; $l.AutoSize = $true; $l.Dock = 'Left'
    $l.TextAlign = 'MiddleLeft'
    $l.Font = $script:FontTitle
    $p.Controls.Add($l)
    return $p
}

# 슬라이더 + 숫자 입력 한 줄 (강도·품질용)
function New-SliderRow([string]$label, [int]$min, [int]$max, [int]$val, [string]$unit) {
    $row = New-Flow
    $row.Controls.Add((New-Label $label))
    # 둥근 슬라이드바 (Windows 기본 TrackBar 대신)
    $tr = New-Object RoundSlider
    $tr.S = $script:Scale
    $tr.Maximum = $max; $tr.Minimum = $min
    $tr.Value = [Math]::Max($min, [Math]::Min($max, $val))
    $tr.Size = New-Size (P 220) (Get-ChipH)
    $tr.Margin = New-Pad 0 0 (P 6) 0
    $tr.Anchor = 'Left'
    # 숫자 칸: 리사이즈 칸과 같은 둥근 입력칸 + ▾ 자주 쓰는 값 목록
    $num = New-Object RoundNumber
    $num.S = $script:Scale; $num.Font = $script:Font
    $num.Minimum = $min; $num.Maximum = $max
    $presets = if ($max -le 60) { @(8, 14, 20, 30, 45, 60) } else { @(100, 95, 90, 85, 80, 70) }
    foreach ($v in $presets) { if ($v -ge $min -and $v -le $max) { $num.Items.Add([string]$v) } }
    $num.Size = New-Size (P 82) (Get-ChipH)
    $num.Value = $tr.Value
    $num.Anchor = 'Left'
    $num.Margin = New-Pad 0 (P 3) (P 2) (P 3)
    $tr.Tag = $num; $num.Tag = $tr
    $tr.add_ValueChanged({ param($s, $e) if ([int]$s.Tag.Value -ne $s.Value) { $s.Tag.Value = $s.Value } })
    $num.add_ValueChanged({ param($s, $e) $v = [int]$s.Value; if ($s.Tag.Value -ne $v) { $s.Tag.Value = $v } })
    $row.Controls.Add($tr); $row.Controls.Add($num)
    if ($unit) { $ul = New-Label $unit; $ul.Margin = New-Pad (P 3) (P 6.6) (P 6) (P 3.4); $row.Controls.Add($ul) }
    $link = New-LinkLabel '기본값으로'
    $link.Tag = @{ Num = $num; Def = $val }
    $link.add_Click({ param($s, $e) $s.Tag.Num.Value = $s.Tag.Def })
    $row.Controls.Add($link)
    return @{ Row = $row; Track = $tr; Num = $num }
}

function New-Dialog([string]$title) {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $title
    $d.Font = $script:Font
    $d.BackColor = $script:ColBg
    $d.FormBorderStyle = 'FixedDialog'
    $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.ShowInTaskbar = $false
    $d.StartPosition = 'CenterParent'
    $d.TopMost = $true
    return $d
}

function Show-Warn([string]$msg) {
    if ($script:ReadSilent) { return }   # 실시간 미리보기 갱신 중에는 경고창을 띄우지 않음
    [void][System.Windows.Forms.MessageBox]::Show($script:SD.Form, $msg, '입력 확인', 'OK', 'Warning')
}

# 칩 묶음에서 선택된 항목의 키
function Get-Checked($chips, [string]$default) {
    foreach ($k in $chips.Keys) { if ($chips[$k].Checked) { return $k } }
    return $default
}

# ---------------- 선택지: 이전 설정 사용 vs 새로 설정 ----------------
function Show-ChoiceDialog($prev, [int]$count) {
    $d = New-Dialog '작업 선택'
    $root = New-Flow 'TopDown'

    $h = New-Label "${count}개 항목을 받았습니다. 어떻게 처리할까요?"
    $h.Font = $script:FontTitle
    $h.Margin = New-Pad (P 2) 0 0 (P 10)
    $root.Controls.Add($h)

    $card = New-Card
    $card.Controls.Add((New-Header '이전 설정'))
    foreach ($line in (Get-Desc $prev)) {
        $lb = New-Label $line
        $lb.MaximumSize = New-Size (Get-InnerW) 0
        $lb.Margin = New-Pad 0 (P 2) 0 (P 2)
        $card.Controls.Add($lb)
    }
    $root.Controls.Add($card)

    # 버튼 줄: 왼쪽 끝 [미리보기](창 유지) / 오른쪽 [이전 설정 그대로][새로 설정][취소](창 닫음)
    $btns = New-Object System.Windows.Forms.Panel
    $btns.Size = New-Size (Get-CardW) (P 44)
    $btns.Margin = New-Pad 0
    $right = New-Flow 'RightToLeft'
    $right.Dock = 'Right'
    $left = New-Flow 'LeftToRight'
    $left.Dock = 'Left'
    $b3 = New-Button '취소';              $b3.DialogResult = 'Cancel'
    $b2 = New-Button '새로 설정';         $b2.DialogResult = 'No'
    $b1 = New-Button '이전 설정 그대로' $true;  $b1.DialogResult = 'Yes'
    $b4 = New-Button '미리보기' -Accent
    $script:ChoiceForm = $d; $script:ChoicePrev = $prev
    $b4.add_Click({ Show-PreviewDialog $script:WorkPaths $script:ChoicePrev $script:ChoiceForm })
    $b4.Enabled = ($null -ne $script:WorkPaths)
    $right.Controls.Add($b3); $right.Controls.Add($b2); $right.Controls.Add($b1)
    $left.Controls.Add($b4)
    $btns.Controls.Add($right); $btns.Controls.Add($left)
    $root.Controls.Add($btns)

    $d.Controls.Add($root)
    $root.Location = New-Object System.Drawing.Point -ArgumentList (P 16), (P 14)
    $root.PerformLayout()
    $pref = $root.PreferredSize
    $d.ClientSize = New-Size ($pref.Width + (P 32)) ($pref.Height + (P 24))   # 좌우 여백 같게
    $d.AcceptButton = $b1
    $d.CancelButton = $b3
    $r = $d.ShowDialog($script:Main)
    $d.Dispose()
    if ($r -eq [System.Windows.Forms.DialogResult]::Yes) { return 'prev' }
    if ($r -eq [System.Windows.Forms.DialogResult]::No)  { return 'new' }
    return 'cancel'
}

# ---------------- 미리보기 창 ----------------
# 받은 이미지들을 주어진 설정으로 처리해 보기만 함 (파일 저장 없음)
#  -Live: 설정 창 옆에 모달이 아닌 창으로 띄우고, 설정이 바뀌면 다시 그림 (Request-PreviewRefresh)
function Show-PreviewDialog($paths, $o, $owner, [switch]$Live) {
    $jobs = Get-Jobs $paths $o
    if ($jobs.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show($owner, '미리 볼 이미지가 없어요. (지원 형식: png, jpg, jpeg, bmp)', '미리보기', 'OK', 'Information')
        return
    }
    $script:PV = @{ Jobs = $jobs; Cs = (New-CsOpts $o); Result = $null; Index = -1; Live = [bool]$Live; Busy = $false; Again = $false }
    $pv = $script:PV

    $f = New-Object System.Windows.Forms.Form
    $f.Text = if ($Live) { '실시간 미리보기 (저장되지 않음)' } else { '미리보기 (저장되지 않음)' }
    $f.Font = $script:Font
    $f.BackColor = $script:ColBg
    $f.ShowInTaskbar = $false; $f.MinimizeBox = $false
    $f.StartPosition = 'CenterParent'
    $f.TopMost = $true
    $f.KeyPreview = $true
    $wa = [System.Windows.Forms.Screen]::FromControl($owner).WorkingArea
    $f.Size = New-Size ([int]($wa.Width * 0.75)) ([int]($wa.Height * 0.8))
    $f.MinimumSize = New-Size (P 640) (P 420)
    $f.Padding = New-Pad (P 10)
    $pv.Form = $f
    if ($Live) {
        # 설정 창 오른쪽에 나란히 배치 (자리가 모자라면 설정 창을 왼쪽 끝으로 옮김)
        $gap = P 8
        if ($wa.Right - $owner.Right - 2 * $gap -lt (P 640)) { $owner.Left = $wa.Left + $gap }
        $x = $owner.Right + $gap
        $w = $wa.Right - $x - $gap
        if ($w -ge (P 640)) {
            $f.StartPosition = 'Manual'
            $f.Location = New-Object System.Drawing.Point -ArgumentList $x, $owner.Top
            $f.Size = New-Size $w ([Math]::Max((P 420), [Math]::Min($owner.Height, $wa.Bottom - $owner.Top)))
        }
        $t = New-Object System.Windows.Forms.Timer
        $t.Interval = 400
        $t.add_Tick({ $script:PV.Timer.Stop(); Update-LivePreview })
        $pv.Timer = $t
    }

    # 왼쪽: 이미지 목록 (둥근 흰 카드 안에 테두리 없는 목록)
    $list = New-Object System.Windows.Forms.ListBox
    $list.Dock = 'Fill'
    $list.IntegralHeight = $false
    $list.BorderStyle = 'None'
    $list.HorizontalScrollbar = $true
    foreach ($j in $jobs) { [void]$list.Items.Add($(if ($j.Sub) { [string]$j.Sub + '\' + $j.File.Name } else { $j.File.Name })) }
    $pv.List = $list
    $listCard = New-Object CardPanel
    $listCard.S = $script:Scale
    $listCard.Dock = 'Fill'
    $listCard.Padding = New-Pad (P 8) (P 8) (P 4) (P 8)
    $listCard.Controls.Add($list)

    # 위쪽: 왼쪽 보기 방식 + 정보, 오른쪽 끝 [닫기]
    $top = New-Object System.Windows.Forms.Panel
    $top.Dock = 'Top'
    $topLeft = New-Flow 'LeftToRight'
    $topLeft.Dock = 'Left'
    $close = New-Button '닫기'
    $close.DialogResult = 'Cancel'
    $close.Height = Get-ChipH   # 칩과 같은 높이 (일반 버튼 크기, 늘어나지 않게 흐름 패널에 넣음)
    $close.Margin = New-Pad 0 (P 3) 0 (P 3)
    $topRight = New-Flow 'RightToLeft'
    $topRight.Dock = 'Right'
    $topRight.Controls.Add($close)
    $pv.Chips = [ordered]@{}
    $views = [ordered]@{ zoom = 'UID 부분 비교'; final = '결과 전체'; orig = '원본 전체' }
    $first = if ($o['mask']) { 'zoom' } else { 'final' }
    foreach ($k in $views.Keys) {
        $c = New-Chip $views[$k] ($k -eq $first) 'pv'
        $c.add_CheckedChanged({ Update-PreviewImage })
        $topLeft.Controls.Add($c); $pv.Chips[$k] = $c
    }
    if (-not $o['mask']) { $pv.Chips['zoom'].Enabled = $false }
    $info = New-Label ''
    $info.Margin = New-Pad (P 12) (P 6.6) 0 (P 3.4)
    $topLeft.Controls.Add($info); $pv.Info = $info
    $top.Controls.Add($topLeft); $top.Controls.Add($topRight)
    $top.Height = (Get-ChipH) + (P 6) + (P 10)   # 칩 줄 높이 + 아래 여백 10 (이미지 상자와 간격)
    $top.Padding = New-Pad 0 0 0 (P 10)

    # 가운데: 이미지 (둥근 모서리 상자)
    $pic = New-Object RoundImageView
    $pic.S = $script:Scale
    $pic.Dock = 'Fill'
    $pv.Pic = $pic
    $center = New-Object System.Windows.Forms.Panel
    $center.Dock = 'Fill'
    $center.Controls.Add($pic)
    $center.Controls.Add($top)

    # 목록 | 미리보기 사이 경계를 끌어 폭 조절
    $split = New-Object System.Windows.Forms.SplitContainer
    $split.Dock = 'Fill'
    $split.SplitterWidth = P 10
    $split.BackColor = $script:ColBg
    $split.Panel1.BackColor = $script:ColBg; $split.Panel2.BackColor = $script:ColBg
    $split.Panel1.Controls.Add($listCard)
    $split.Panel2.Controls.Add($center)
    $pv.Split = $split
    # 경계 가운데 손잡이 표시 (끌어서 폭을 바꿀 수 있다는 표시)
    $split.add_Paint({
        param($s, $e)
        $r = $s.SplitterRectangle
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $pen = New-Object System.Drawing.Pen ((New-Rgb 185 185 185)), ([float](P 3))
        $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        $cx = [float]($r.X + $r.Width / 2.0); $cy = [float]($r.Y + $r.Height / 2.0); $hl = [float](P 18)
        $g.DrawLine($pen, $cx, ($cy - $hl), $cx, ($cy + $hl))
        $pen.Dispose()
    })

    $f.Controls.Add($split)
    $f.CancelButton = $close
    $f.add_Shown({
        # 창 크기가 정해진 뒤 경계 위치·최소 폭 지정 (만들 때 지정하면 기본 크기 기준이라 예외가 날 수 있음)
        $sp = $script:PV.Split
        $sp.Panel1MinSize = P 120
        $sp.Panel2MinSize = P 320
        $sp.SplitterDistance = [Math]::Min((P 230), [Math]::Max((P 120), $sp.Width - (P 330)))
    })

    $list.add_SelectedIndexChanged({ Update-PreviewSelection })
    $f.add_Shown({ $script:PV.List.SelectedIndex = 0; $script:PV.List.Focus() })
    if ($Live) {
        # 설정 창과 함께 쓰는 창: 모달이 아니므로 닫기·Esc를 직접 처리하고, 닫힐 때 정리
        $close.add_Click({ $script:PV.Form.Close() })
        $f.add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Escape') { $s.Close() } })
        $f.add_FormClosed({ Close-PreviewResources })
        $f.Show($owner)
    } else {
        [void]$f.ShowDialog($owner)
        Close-PreviewResources
        $f.Dispose()
    }
}

function Close-PreviewResources {
    $pv = $script:PV
    if (-not $pv) { return }
    if ($pv.Timer) { $pv.Timer.Stop(); $pv.Timer.Dispose(); $pv.Timer = $null }
    if ($pv.Pic) { $pv.Pic.Image = $null }
    if ($pv.Result) { $pv.Result.Dispose(); $pv.Result = $null }
    $script:PV = $null
    [System.GC]::Collect()
}

function Update-PreviewSelection {
    $pv = $script:PV
    if (-not $pv) { return }
    if ($pv.Busy) { $pv.Again = $true; return }   # 그리는 중에 또 바뀌면 끝난 뒤 한 번 더
    $i = $pv.List.SelectedIndex
    if ($i -lt 0 -or $i -eq $pv.Index) { return }
    $pv.Index = $i
    $pv.Busy = $true
    $job = $pv.Jobs[$i]
    $pv.Pic.Image = $null
    if ($pv.Result) { $pv.Result.Dispose(); $pv.Result = $null }
    $pv.Info.Text = '처리 중…'
    $pv.Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $pv.Result = [UidImg]::Preview($job.File.FullName, $pv.Cs)
        $fin = $pv.Result.Final
        $pv.Info.Text = ('{0}/{1}  ·  {2}  ·  결과 {3}x{4}' -f ($i + 1), $pv.Jobs.Count, (Convert-Notes $pv.Result.Notes), $fin.Width, $fin.Height)
    } catch {
        $e = $_.Exception
        while ($e.InnerException) { $e = $e.InnerException }
        $pv.Info.Text = '미리보기 실패: ' + $e.Message
    } finally {
        $pv.Busy = $false
        if (-not $pv.Form.IsDisposed) { $pv.Form.Cursor = [System.Windows.Forms.Cursors]::Default }
    }
    if ($pv.Form.IsDisposed) { return }
    if ($pv.Again) { $pv.Again = $false; $pv.Index = -1; Update-PreviewSelection; return }
    Update-PreviewImage
}

function Update-PreviewImage {
    $pv = $script:PV
    if (-not $pv -or -not $pv.Pic) { return }
    $r = $pv.Result
    if (-not $r) { $pv.Pic.Image = $null; return }
    $v = Get-Checked $pv.Chips 'final'
    $img = switch ($v) { 'zoom' { $r.Zoom } 'orig' { $r.Orig } default { $r.Final } }
    if ($null -eq $img) { $img = $r.Final }
    $pv.Pic.Image = $img
}

# ---------------- 작업 설정 창 ----------------
# 내용 높이에 맞춰 창 크기를 조절 (화면보다 길면 스크롤)
function Update-DialogSize {
    $sd = $script:SD
    $d = $sd.Form
    $sd.Root.PerformLayout()
    $pref = $sd.Root.PreferredSize
    $wa = [System.Windows.Forms.Screen]::FromControl($script:Main).WorkingArea
    $need = $pref.Height + (P 16) + $sd.Footer.Height
    $maxH = [int]($wa.Height * 0.92)
    $h = [Math]::Min($need, $maxH)
    $w = $pref.Width + (P 32)
    if ($need -gt $maxH) { $w += [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth }
    $d.ClientSize = New-Size $w $h
    if ($d.Visible) {
        if ($d.Bottom -gt $wa.Bottom) { $d.Top = [Math]::Max($wa.Top, $wa.Bottom - $d.Height) }
        if ($d.Right -gt $wa.Right) { $d.Left = [Math]::Max($wa.Left, $wa.Right - $d.Width) }
    }
}

function Update-FillPreview {
    $sd = $script:SD
    $hex = [string]$sd.FillColor
    $sd.FillPreview.BackColor = [System.Drawing.ColorTranslator]::FromHtml($hex)
    $sd.FillText.Text = $hex.ToUpper()
    Request-PreviewRefresh
}

function Update-SettingsState {
    $sd = $script:SD
    # UID 가리기
    $maskOn = $sd.MaskToggle.Checked
    $sd.MaskBody.Enabled = $maskOn
    $mode = Get-Checked $sd.MaskChips 'blur'
    $sd.BlurRow.Visible = ($mode -eq 'blur')
    $sd.PixRow.Visible  = ($mode -eq 'pixelate')
    $sd.FillRow.Visible = ($mode -eq 'fill')
    $sd.InpaintHint.Visible  = ($mode -eq 'inpaint')

    # 크롭
    $custom = ((Get-Checked $sd.CropChips 'none') -eq 'custom')
    $sd.CropBody.Enabled = $custom
    $sd.PillarBody.Visible = ((Get-Checked $sd.CropChips 'none') -eq 'letterbox')
    $sd.CropSuffix.Text = if ((Get-Checked $sd.CUnitChips 'percent') -eq 'px') { 'px' } else { '%' }

    # 리사이즈
    $sd.ResizeBody.Enabled = $sd.ResizeToggle.Checked
    $unit = Get-Checked $sd.RUnitChips 'percent'
    if ($sd.ResizeUnitShown -ne $unit) {
        $sd.ResizeVals[$sd.ResizeUnitShown] = $sd.RCombo.Text
        $sd.RCombo.Items.Clear()
        $items = if ($unit -eq 'px') { @('3840', '2560', '1920', '1600', '1280') } else { @('75', '50', '25') }
        foreach ($v in $items) { [void]$sd.RCombo.Items.Add($v) }
        $sd.RCombo.Text = [string]$sd.ResizeVals[$unit]
        $sd.ResizeUnitShown = $unit
    }
    $sd.RSuffix.Text = if ($unit -eq 'px') { 'px' } else { '%' }

    # 저장 포맷 / 위치
    $sd.JpgBody.Visible = ((Get-Checked $sd.FmtChips 'original') -eq 'jpg')
    $sd.OutBox.Enabled = $sd.OutToggle.Checked
    $sd.KeepToggle.Enabled = $sd.OutToggle.Checked

    Update-DialogSize
    Request-PreviewRefresh
}

function Confirm-Settings {
    $o = Read-SettingsDialog
    if ($null -eq $o) { return }
    $script:SD.Result = $o
    $script:SD.Form.DialogResult = [System.Windows.Forms.DialogResult]::OK
}

# 설정 창의 현재 입력값을 옵션으로 읽음 (잘못된 값이면 안내 후 $null)
function Read-SettingsDialog {
    $sd = $script:SD
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $flt = [System.Globalization.NumberStyles]::Float

    $crop  = Get-Checked $sd.CropChips 'none'
    $cunit = Get-Checked $sd.CUnitChips 'percent'
    $mode  = Get-Checked $sd.MaskChips 'blur'
    $fmt   = Get-Checked $sd.FmtChips 'original'
    $runit = Get-Checked $sd.RUnitChips 'percent'

    # 크롭: 가장자리에서 잘라낼 양
    $m = New-Object System.Collections.Generic.List[double]
    foreach ($tb in $sd.BoxTexts) {
        $v = 0.0
        if ($crop -eq 'custom') {
            if (-not [double]::TryParse($tb.Text.Trim(), $flt, $inv, [ref]$v) -or $v -lt 0) {
                Show-Warn '크롭 값에는 0 이상의 숫자를 입력해 주세요.'; return
            }
        } else { [void][double]::TryParse($tb.Text.Trim(), $flt, $inv, [ref]$v); if ($v -lt 0) { $v = 0.0 } }
        $m.Add($v)
    }
    if ($crop -eq 'custom' -and $cunit -eq 'percent') {
        if (($m[0] + $m[2]) -ge 100 -or ($m[1] + $m[3]) -ge 100) {
            Show-Warn '비율 크롭은 왼쪽+오른쪽, 위+아래가 각각 100% 미만이어야 해요.'; return
        }
    }

    # 리사이즈
    $sd.ResizeVals[$sd.ResizeUnitShown] = $sd.RCombo.Text
    $pct = Get-Num $sd.ResizeVals['percent'] 50 1 100
    $wpx = [int](Get-Num $sd.ResizeVals['px'] 1920 16 100000)
    if ($sd.ResizeToggle.Checked) {
        $d0 = 0.0
        $txt = ([string]$sd.ResizeVals[$runit]).Trim()
        if ($runit -eq 'percent') {
            if (-not [double]::TryParse($txt, $flt, $inv, [ref]$d0) -or $d0 -lt 1 -or $d0 -gt 100) {
                Show-Warn '리사이즈 비율은 1~100 사이 숫자로 입력해 주세요.'; return
            }
            $pct = $d0
        } else {
            if (-not [double]::TryParse($txt, $flt, $inv, [ref]$d0) -or $d0 -lt 16) {
                Show-Warn '리사이즈 가로 값은 16 이상의 숫자로 입력해 주세요.'; return
            }
            $wpx = [int][Math]::Round($d0)
        }
    }

    $outDir = $sd.OutBox.Text.Trim()
    if ($sd.OutToggle.Checked -and -not $script:ReadForPreview) {   # 미리보기는 저장하지 않으므로 저장 위치 검사 생략
        if (-not $outDir) { Show-Warn '저장 폴더를 지정해 주세요.'; return }
        if (-not [System.IO.Path]::IsPathRooted($outDir)) {
            Show-Warn "저장 폴더는 전체 경로로 지정해 주세요.`r`n(예: D:\Screenshots\Result)"; return
        }
    }

    $o = [ordered]@{
        mask           = $sd.MaskToggle.Checked
        legacy_uid     = [bool]$sd.LegacyToggle.Checked
        mask_mode      = $mode
        blur_radius    = [int]$sd.BlurUi.Num.Value
        pixel_block    = [int]$sd.PixUi.Num.Value
        pixel_harden   = [bool]$sd.PixHarden.Checked
        fill_color     = [string]$sd.FillColor
        crop           = $crop
        crop_pillar    = [bool]$sd.PillarToggle.Checked
        crop_unit      = $cunit
        crop_margin    = [double[]]$m.ToArray()
        resize         = $sd.ResizeToggle.Checked
        resize_unit    = $runit
        resize_percent = $pct
        resize_width   = $wpx
        format         = $fmt
        jpg_quality    = [int]$sd.JpgUi.Num.Value
        out_custom     = $sd.OutToggle.Checked
        out_dir        = $outDir
        keep_structure = [bool]($sd.OutToggle.Checked -and $sd.KeepToggle.Checked)
    }
    if (-not $script:ReadForPreview -and -not ($o.mask -or $o.crop -ne 'none' -or $o.resize -or $o.format -ne 'original')) {
        Show-Warn '선택된 작업이 없어요.'; return
    }
    return $o
}

# ---------------- 실시간 미리보기 (설정 창과 함께 띄움) ----------------
function Open-LivePreview {
    $pv = $script:PV
    if ($pv -and $pv.Live -and $pv.Form -and -not $pv.Form.IsDisposed) { $pv.Form.Activate(); Request-PreviewRefresh; return }
    $script:ReadForPreview = $true
    try { $o = Read-SettingsDialog } finally { $script:ReadForPreview = $false }
    if ($null -eq $o) { return }
    Show-PreviewDialog $script:WorkPaths $o $script:SD.Form -Live
}

# 설정이 바뀔 때마다 호출: 잠시 기다렸다가(연속 입력 묶음) 미리보기 다시 그림
function Request-PreviewRefresh {
    $pv = $script:PV
    if (-not $pv -or -not $pv.Live -or -not $pv.Form -or $pv.Form.IsDisposed) { return }
    $pv.Timer.Stop(); $pv.Timer.Start()
}

function Update-LivePreview {
    $pv = $script:PV
    if (-not $pv -or -not $pv.Form -or $pv.Form.IsDisposed) { return }
    $script:ReadForPreview = $true; $script:ReadSilent = $true
    try { $o = Read-SettingsDialog } finally { $script:ReadForPreview = $false; $script:ReadSilent = $false }
    if ($null -eq $o) { $pv.Info.Text = '설정 값을 확인해 주세요. (미리보기가 갱신되지 않았어요)'; return }
    $pv.Cs = New-CsOpts $o
    $pv.Chips['zoom'].Enabled = [bool]$o['mask']
    if (-not $o['mask'] -and $pv.Chips['zoom'].Checked) { $pv.Chips['zoom'].Checked = $false; $pv.Chips['final'].Checked = $true }
    $pv.Index = -1
    Update-PreviewSelection
}

function Show-SettingsDialog($base) {
    $script:SD = @{ Result = $null }
    $sd = $script:SD
    $d = New-Dialog '작업 설정'
    $sd.Form = $d
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $onChange = { Update-SettingsState }
    $root = New-Flow 'TopDown'
    $sd.Root = $root

    # ── UID 가리기 ──
    $sd.MaskToggle = New-Toggle '사용' ([bool]$base['mask'])
    $sd.MaskToggle.add_CheckedChanged($onChange)
    $card = New-Card
    $card.Controls.Add((New-Header 'UID 가리기' $sd.MaskToggle))
    $body = New-Flow 'TopDown'
    $sd.MaskBody = $body
    $row = New-Flow
    $row.Controls.Add((New-Label '방식'))
    $sd.MaskChips = [ordered]@{}
    foreach ($k in $MaskModes.Keys) {
        $c = New-Chip $MaskModes[$k] ($base['mask_mode'] -eq $k) 'mask'
        $c.add_CheckedChanged($onChange)
        $row.Controls.Add($c); $sd.MaskChips[$k] = $c
    }
    $body.Controls.Add($row)

    # 블러·모자이크: [수치 조절 줄] + [설명]을 한 묶음으로 (방식을 바꿔 숨겼다 보여도 순서가 바뀌지 않게)
    $sd.BlurUi = New-SliderRow '블러 강도' $StrengthMin $StrengthMax ([int]$base['blur_radius']) ''
    $sd.PixUi = New-SliderRow '블록 크기' $StrengthMin $StrengthMax ([int]$base['pixel_block']) 'px'
    $strengthText = "기본값은 4K 기준, 강도가 약하면 UID가 잘 안 가려질 수 있어요. (최소값 $StrengthMin)"
    foreach ($ui in $sd.BlurUi, $sd.PixUi) {
        $grp = New-Flow 'TopDown'
        $grp.Margin = New-Pad 0 (P 6) 0 0   # 방식(칩) 줄과 살짝 띄움 (단색 색상 줄과 같은 간격)
        $grp.Controls.Add($ui.Row)
        $grp.Controls.Add((New-Hint $strengthText))
        if ($ui -eq $sd.PixUi) {
            # 모자이크 강화: 미리 흐린 뒤 모자이크. 2.2 버전 옵션과 같은 모양(오른쪽 토글 + 바로 아래 설명)
            $opt = New-OptionToggle '강화 모자이크' ([bool]$base['pixel_harden']) '기존 모자이크 과정에 추가 처리를 하여 UID 식별을 어렵게 해요.'
            $sd.PixHarden = $opt.Toggle
            $grp.Controls.Add($opt.Box)
        }
        $ui.Group = $grp
        $body.Controls.Add($grp)
    }
    $sd.BlurRow = $sd.BlurUi.Group; $sd.PixRow = $sd.PixUi.Group
    # 기본값(링크)은 설정 파일 값이 아니라 고정 기본값으로 되돌리도록 지정
    $sd.BlurUi.Row.Controls[$sd.BlurUi.Row.Controls.Count - 1].Tag.Def = [int]$Defaults['blur_radius']
    $sd.PixUi.Row.Controls[$sd.PixUi.Row.Controls.Count - 1].Tag.Def = [int]$Defaults['pixel_block']

    # 단색 색상
    # 한 줄: [색상] 검정 · 흰색 · 색 선택… · (스포이드 아이콘) ■ #000000 기본값으로
    $sd.FillColor = [string]$base['fill_color']
    $fr = New-Flow 'LeftToRight'
    $fr.Margin = New-Pad 0 (P 6) 0 0
    $fr.Controls.Add((New-Label '색상'))
    $sd.FillChips = [ordered]@{}
    $presets = @( @('검정', '#000000'), @('흰색', '#FFFFFF') )
    foreach ($pr in $presets) {
        $c = New-Chip $pr[0] ($sd.FillColor.ToUpper() -eq $pr[1]) 'fill'
        $c.HasSwatch = $true
        $c.Swatch = [System.Drawing.ColorTranslator]::FromHtml($pr[1])
        $c.Tag = $pr[1]
        $c.Fit()
        $c.add_CheckedChanged({ param($s, $e) if ($s.Checked) { $script:SD.FillColor = [string]$s.Tag; Update-FillPreview } })
        $fr.Controls.Add($c); $sd.FillChips[$pr[0]] = $c
    }
    $pick = New-Button '색 선택…' $false 70
    $pick.add_Click({
        $s = $script:SD
        $cd = New-Object System.Windows.Forms.ColorDialog
        $cd.FullOpen = $true
        $cd.Color = [System.Drawing.ColorTranslator]::FromHtml([string]$s.FillColor)
        if ($cd.ShowDialog($s.Form) -eq [System.Windows.Forms.DialogResult]::OK) {
            foreach ($ch in $s.FillChips.Values) { $ch.Checked = $false }
            $s.FillColor = ('#{0:X2}{1:X2}{2:X2}' -f $cd.Color.R, $cd.Color.G, $cd.Color.B)
            Update-FillPreview
        }
        $cd.Dispose()
    })
    $drop = New-Object DropperButton
    $drop.S = $script:Scale
    $drop.Size = New-Size (Get-ChipH) (Get-ChipH)
    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.SetToolTip($drop, '스포이드: 화면에서 색 가져오기')
    $sd.Tips = $tip
    $drop.add_Click({
        # 화면 어디서든(실시간 미리보기 창의 이미지 포함) 클릭한 곳의 색을 가져옴
        $s = $script:SD
        $col = [System.Drawing.Color]::Empty
        if ([ScreenPicker]::Pick($s.Form, $script:Scale, $script:Font, [ref]$col)) {
            $s.FillColor = ('#{0:X2}{1:X2}{2:X2}' -f $col.R, $col.G, $col.B)
            foreach ($ch in $s.FillChips.Values) { $ch.Checked = ($ch.Tag -eq $s.FillColor) }
            Update-FillPreview
        }
    })
    # 한 줄에 들어가도록 색 선택 버튼·칩 좌우 여백을 줄임
    $pick.Size = New-Size ((Measure-UiText $pick.Text) + (P 20)) (Get-ChipH)
    foreach ($ch in $sd.FillChips.Values) { $ch.Width -= (P 8) }
    foreach ($b in $pick, $drop) { $b.Margin = New-Pad (P 2) (P 3) (P 3) (P 3) }
    $sd.FillPreview = New-Object System.Windows.Forms.Label
    $sd.FillPreview.AutoSize = $false; $sd.FillPreview.Size = New-Size (P 22) (P 22)
    $sd.FillPreview.BorderStyle = 'FixedSingle'; $sd.FillPreview.Anchor = 'Left'
    $sd.FillPreview.Margin = New-Pad (P 4) (P 4) (P 4) (P 4)
    $sd.FillText = New-Label ''
    $sd.FillText.Font = $script:FontSmall
    $flink = New-LinkLabel '기본값으로'
    $flink.add_Click({
        $s = $script:SD
        $s.FillColor = [string]$Defaults['fill_color']
        foreach ($ch in $s.FillChips.Values) { $ch.Checked = ($ch.Tag -eq $s.FillColor) }
        Update-FillPreview
    })
    $fr.Controls.Add($pick); $fr.Controls.Add($drop)
    $fr.Controls.Add($sd.FillPreview); $fr.Controls.Add($sd.FillText); $fr.Controls.Add($flink)
    $sd.FillText.Margin = New-Pad (P 2) (P 6.6) (P 2) (P 3.4)
    $flink.Margin = New-Pad (P 4) (P 6.6) 0 (P 3.4)
    # 같은 줄 항목은 세로 가운데 정렬 (흐름 배치에서 Anchor=Left)
    foreach ($ctl in $fr.Controls) { $ctl.Anchor = 'Left' }
    $sd.FillRow = $fr; $body.Controls.Add($fr)
    Update-FillPreview

    $sd.InpaintHint = New-Hint '주변 배경으로 UID 자리를 채워요. 배경이 복잡하면 흔적이 보일 수 있어요.'
    $sd.InpaintHint.Margin = New-Pad 0 (P 6) 0 0   # 방식(칩) 줄과 간격 (다른 방식의 줄과 같게)
    $body.Controls.Add($sd.InpaintHint)
    $opt = New-OptionToggle '2.2 버전까지의 이미지 (~25.04.28)' ([bool]$base['legacy_uid']) 'UID 위치가 달라진 2.3 버전 이전의 이미지용 옵션. 16:9 화면에만 적용돼요.'
    $sd.LegacyToggle = $opt.Toggle
    $body.Controls.Add($opt.Box)
    $card.Controls.Add($body)
    $root.Controls.Add($card)

    # ── 크롭 ──
    $card = New-Card
    $card.Controls.Add((New-Header '크롭'))
    $row = New-Flow
    $sd.CropChips = [ordered]@{}
    foreach ($k in $CropModes.Keys) {
        $c = New-Chip $CropModes[$k] ($base['crop'] -eq $k) 'crop'
        $c.add_CheckedChanged($onChange)
        $row.Controls.Add($c); $sd.CropChips[$k] = $c
    }
    $card.Controls.Add($row)
    $sd.PillarToggle = New-Toggle '울트라와이드 좌우 레터박스 제거' ([bool]$base['crop_pillar'])
    $pillarRow = New-Object System.Windows.Forms.Panel
    $pillarRow.Size = New-Size (Get-InnerW) (P 30)
    $pillarRow.Margin = New-Pad 0 (P 4) 0 0
    $sd.PillarToggle.Dock = 'Right'
    $pillarRow.Controls.Add($sd.PillarToggle)
    $sd.PillarBody = New-Flow 'TopDown'
    $sd.PillarBody.Controls.Add($pillarRow)
    $card.Controls.Add($sd.PillarBody)
    $body = New-Flow 'TopDown'
    $sd.CropBody = $body
    $row = New-Flow
    $row.Controls.Add((New-Label '단위'))
    $sd.CUnitChips = [ordered]@{}
    foreach ($k in $Units.Keys) {
        $c = New-Chip $Units[$k] ($base['crop_unit'] -eq $k) 'cunit'
        $c.add_CheckedChanged($onChange)
        $row.Controls.Add($c); $sd.CUnitChips[$k] = $c
    }
    $body.Controls.Add($row)
    $row = New-Flow
    $sd.BoxTexts = New-Object System.Collections.Generic.List[object]
    $names = @('왼쪽', '위', '오른쪽', '아래')
    for ($i = 0; $i -lt 4; $i++) {
        $row.Controls.Add((New-Label $names[$i]))
        $tb = New-Input 62 ([double]@($base['crop_margin'])[$i]).ToString('0.##', $inv)
        $row.Controls.Add($tb); $sd.BoxTexts.Add($tb)
    }
    $sd.CropSuffix = New-Label '%'
    $sd.CropSuffix.Margin = New-Pad (P 3) (P 6.6) (P 6) (P 3.4)
    $row.Controls.Add($sd.CropSuffix)
    $body.Controls.Add($row)
    $card.Controls.Add($body)
    $card.Controls.Add((New-Hint '각 가장자리에서 잘라낼 양을 입력해요.'))
    $card.Controls.Add((New-Hint '해상도가 다른 여러 이미지를 처리시 픽셀 단위는 범위가 달라지므로 비율을 권장해요.' $true))
    $card.Controls.Add((New-Hint '레터박스 제거는 시네마틱으로 판별된 이미지에만 적용돼요.'))
    $root.Controls.Add($card)

    # ── 리사이즈 ──
    $sd.ResizeToggle = New-Toggle '사용' ([bool]$base['resize'])
    $sd.ResizeToggle.add_CheckedChanged($onChange)
    $card = New-Card
    $card.Controls.Add((New-Header '리사이즈' $sd.ResizeToggle))
    $body = New-Flow
    $sd.ResizeBody = $body
    $body.Controls.Add((New-Label '단위'))
    $sd.RUnitChips = [ordered]@{}
    foreach ($k in $Units.Keys) {
        $c = New-Chip $Units[$k] ($base['resize_unit'] -eq $k) 'runit'
        $c.add_CheckedChanged($onChange)
        $body.Controls.Add($c); $sd.RUnitChips[$k] = $c
    }
    $sd.ResizeVals = @{ percent = ([double]$base['resize_percent']).ToString('0.##', $inv); px = [string]$base['resize_width'] }
    $sd.ResizeUnitShown = [string]$base['resize_unit']
    $initItems = if ($sd.ResizeUnitShown -eq 'px') { @('3840', '2560', '1920', '1600', '1280') } else { @('75', '50', '25') }
    $sd.RCombo = New-Input 96 ([string]$sd.ResizeVals[$sd.ResizeUnitShown]) $initItems   # 둥근 입력칸 + ▾ 목록
    $sd.RCombo.Margin = New-Pad (P 8) (P 3) (P 2) (P 3)
    $sd.RSuffix = New-Label '%'
    $sd.RSuffix.Margin = New-Pad (P 3) (P 6.6) (P 6) (P 3.4)
    $body.Controls.Add($sd.RCombo); $body.Controls.Add($sd.RSuffix)
    $card.Controls.Add($body)
    $card.Controls.Add((New-Hint '해상도가 다른 여러 이미지를 처리시 픽셀 단위는 범위가 달라지므로 비율을 권장해요.' $true))
    $card.Controls.Add((New-Hint '확대는 하지 않아요. 비율은 1~100%, 가로 px는 원본 가로 이하만 적용돼요.'))
    $root.Controls.Add($card)

    # ── 저장 포맷 ──
    $card = New-Card
    $card.Controls.Add((New-Header '저장 포맷'))
    $row = New-Flow
    $sd.FmtChips = [ordered]@{}
    foreach ($k in $Formats.Keys) {
        $c = New-Chip $Formats[$k] ($base['format'] -eq $k) 'fmt'
        $c.add_CheckedChanged($onChange)
        $row.Controls.Add($c); $sd.FmtChips[$k] = $c
    }
    $card.Controls.Add($row)
    $jb = New-Flow 'TopDown'
    $sd.JpgBody = $jb
    $sd.JpgUi = New-SliderRow 'JPG 품질' 1 100 ([int]$base['jpg_quality']) '%'
    $sd.JpgUi.Row.Controls[$sd.JpgUi.Row.Controls.Count - 1].Tag.Def = [int]$Defaults['jpg_quality']
    $jb.Controls.Add($sd.JpgUi.Row)
    $jb.Controls.Add((New-Hint '1~100%, 높을수록 화질이 좋고 용량이 커요.'))
    $card.Controls.Add($jb)
    $root.Controls.Add($card)

    # ── 저장 위치 ──
    $sd.OutToggle = New-Toggle '직접 지정' ([bool]$base['out_custom'])
    $sd.OutToggle.add_CheckedChanged($onChange)
    $card = New-Card
    $card.Controls.Add((New-Header '저장 위치' $sd.OutToggle))
    $card.Controls.Add((New-Hint "기본값은 원본 폴더 안 '$OutDirName'에 저장되고, '직접 지정' 선택시 변경 가능해요."))
    $row = New-Flow
    $row.Margin = New-Pad 0 (P 6) 0 0
    $browse = New-Button '찾아보기…'
    $browse.Margin = New-Pad 0 (P 3) 0 (P 3)
    $sd.OutBox = New-Input 100 ([string]$base['out_dir'])
    $sd.OutBox.Width = (Get-InnerW) - $browse.Width - (P 8) - (P 2)
    $sd.OutBox.Height = $browse.Height; $browse.Anchor = 'Left'
    $browse.add_Click({
        $s = $script:SD
        $cur = $s.OutBox.Text.Trim()
        $picked = $null
        try { $picked = [FolderPicker]::Pick($s.Form.Handle, '결과를 저장할 폴더를 선택하세요', $cur) }
        catch {
            $fb = New-Object System.Windows.Forms.FolderBrowserDialog
            $fb.Description = '결과를 저장할 폴더를 선택하세요'
            if ($cur -and [System.IO.Directory]::Exists($cur)) { $fb.SelectedPath = $cur }
            if ($fb.ShowDialog($s.Form) -eq [System.Windows.Forms.DialogResult]::OK) { $picked = $fb.SelectedPath }
            $fb.Dispose()
        }
        if ($picked) { $s.OutBox.Text = $picked; $s.OutToggle.Checked = $true }
    })
    $row.Controls.Add($sd.OutBox); $row.Controls.Add($browse)
    $card.Controls.Add($row)
    $opt = New-OptionToggle '원본 폴더 구조 유지' ([bool]$base['keep_structure']) '이 옵션을 켜면 폴더 드롭시 원본 폴더 구조를 그대로 유지하여 저장해요.'
    $sd.KeepToggle = $opt.Toggle
    $card.Controls.Add($opt.Box)
    $root.Controls.Add($card)

    # ── 아래쪽 버튼: 왼쪽 끝 [미리보기](창 유지), 오른쪽 [이 설정으로 실행][취소](창 닫음) ──
    $footer = New-Object System.Windows.Forms.Panel
    $footer.Dock = 'Bottom'
    $footer.Padding = New-Pad (P 16) (P 4) (P 16) (P 12)
    $sd.Footer = $footer
    $fRight = New-Flow 'RightToLeft'; $fRight.Dock = 'Right'
    $fLeft = New-Flow 'LeftToRight'; $fLeft.Dock = 'Left'
    $cancel = New-Button '취소'; $cancel.DialogResult = 'Cancel'
    $ok = New-Button '이 설정으로 실행' $true
    $ok.add_Click({ Confirm-Settings })
    $pvb = New-Button '실시간 미리보기' -Accent
    $pvb.add_Click({ Open-LivePreview })
    $pvb.Enabled = ($null -ne $script:WorkPaths)
    foreach ($b in $cancel, $ok, $pvb) { $b.Margin = New-Pad (P 4) 0 (P 4) 0 }
    $fRight.Controls.Add($cancel); $fRight.Controls.Add($ok)
    $fLeft.Controls.Add($pvb)
    $footer.Controls.Add($fRight); $footer.Controls.Add($fLeft)
    # 버튼 높이에 맞춘 높이 (버튼 아래가 잘리지 않게)
    $footer.Height = $ok.Height + $footer.Padding.Vertical

    $scroll = New-Object System.Windows.Forms.Panel
    $scroll.Dock = 'Fill'; $scroll.AutoScroll = $true
    $scroll.AutoScrollMargin = New-Size (P 16) (P 8)
    $root.Location = New-Object System.Drawing.Point -ArgumentList (P 16), (P 8)
    $scroll.Controls.Add($root)

    $d.Controls.Add($scroll)
    $d.Controls.Add($footer)
    $d.AcceptButton = $ok
    $d.CancelButton = $cancel

    # 실시간 미리보기: 칩·켜기 끄기(Update-SettingsState 경유) 외에 값 입력 칸도 바뀌면 갱신 요청
    $refresh = { Request-PreviewRefresh }
    $sd.LegacyToggle.add_CheckedChanged($refresh)
    $sd.PillarToggle.add_CheckedChanged($refresh)
    $sd.BlurUi.Num.add_ValueChanged($refresh)
    $sd.PixUi.Num.add_ValueChanged($refresh)
    $sd.PixHarden.add_CheckedChanged($refresh)
    foreach ($tb in $sd.BoxTexts) { $tb.add_TextChanged($refresh) }
    $sd.RCombo.add_TextChanged($refresh)

    Update-SettingsState
    $r = $d.ShowDialog($script:Main)
    # 설정 창이 닫히면 함께 띄운 미리보기 창도 닫음
    if ($script:PV -and $script:PV.Live) {
        $pf = $script:PV.Form
        Close-PreviewResources   # 숨겨진 창은 FormClosed가 안 올 수 있어 직접 정리
        if ($pf -and -not $pf.IsDisposed) { $pf.Close(); $pf.Dispose() }
    }
    $d.Dispose()
    if ($r -eq [System.Windows.Forms.DialogResult]::OK) { return $sd.Result }
    return $null
}

# ---------------- 드롭 처리 흐름 ----------------
function Start-Work($paths) {
    $script:WorkPaths = $paths   # 미리보기에서 사용
    $prev = Load-Opts
    $o = $null
    if ($prev) {
        $c = Show-ChoiceDialog $prev $paths.Count
        if ($c -eq 'cancel') { return }
        if ($c -eq 'prev') { $o = $prev } else { $o = Show-SettingsDialog $prev }
    } else {
        $o = Show-SettingsDialog (Copy-Opts $Defaults)
    }
    if ($null -eq $o) { return }

    $p0 = [string]$paths[0]
    if (Use-CustomOut $o) { $script:LastOut = ([string]$o['out_dir']).Trim() }
    elseif ([System.IO.Directory]::Exists($p0)) { $script:LastOut = [System.IO.Path]::Combine($p0, $OutDirName) }
    else { $script:LastOut = [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($p0), $OutDirName) }
    $o['last_out'] = [string]$script:LastOut   # 다음에 실행해도 '최근 결과 폴더'를 열 수 있게 함
    Save-Opts $o

    $script:Zone.Text = '처리 중…'
    $script:Zone.State = 2
    Write-Log ('설정: ' + ((Get-Desc $o) -join ' · '))
    Invoke-Batch $paths $o
}

# 대기 목록(마지막으로 받은 항목) 표시 갱신. 새로 드롭하면 교체되고, [다시 진행]으로 같은 항목을 다시 처리
function Update-QueueBar {
    $q = @($script:Queue | Where-Object { $_ })
    if ($q.Count -eq 0) {
        $script:QWrap.Visible = $false
        $script:IdleText = '여기에 이미지 / 폴더를 드롭하세요'
    } else {
        $nf = @($q | Where-Object { [System.IO.Directory]::Exists($_) }).Count
        $ni = $q.Count - $nf
        $parts = @()
        if ($ni -gt 0) { $parts += "이미지 $ni" + '장' }
        if ($nf -gt 0) { $parts += "폴더 $nf" + '개' }
        $name = [System.IO.Path]::GetFileName(([string]$q[0]).TrimEnd('\'))
        $more = if ($q.Count -gt 1) { ' 외 ' + ($q.Count - 1) + '개' } else { '' }
        $script:QLabel.Text = '대기 중: ' + $name + $more + '  (' + ($parts -join ', ') + ')'
        $script:QWrap.Visible = $true
        $script:IdleText = "기존에 드롭한 이미지가 대기중입니다.`n새로운 이미지 / 폴더를 드롭시 변경됩니다."
    }
    if (-not $script:Busy) { $script:Zone.Text = $script:IdleText }
}

# ---------------- 메인 창 ----------------
function Start-Gui {
    try { [void][UidImg]::SetProcessDPIAware() } catch {}
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $gfx = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $script:Scale = $gfx.DpiX / 96.0
    $gfx.Dispose()
    try {
        Add-Type -TypeDefinition $UiCode -ReferencedAssemblies System.Windows.Forms, System.Drawing -Language CSharp
    } catch {
        Show-Error ("화면 모듈을 준비하지 못했습니다.`r`n`r`n" + $_.Exception.Message) -Fatal
    }
    $script:Font      = New-Object System.Drawing.Font -ArgumentList 'Malgun Gothic', 9.5
    $script:FontSmall = New-Object System.Drawing.Font -ArgumentList 'Malgun Gothic', 9
    $script:FontTitle = New-Object System.Drawing.Font -ArgumentList 'Malgun Gothic', 10.5, ([System.Drawing.FontStyle]::Bold)
    $script:ColBg     = New-Rgb 243 243 243
    $script:IdleText  = '여기에 이미지 / 폴더를 드롭하세요'
    $script:Busy = $false
    $script:LastOut = $null
    $saved = Load-Opts
    if ($saved -and ([string]$saved['last_out']).Trim()) { $script:LastOut = ([string]$saved['last_out']).Trim() }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = '명조 이미지 간편 수정 v' + $AppVersion
    $f.Font = $script:Font
    $f.BackColor = $script:ColBg
    $f.ClientSize  = New-Size (P 580) (P 520)
    $f.MinimumSize = New-Size (P 420) (P 400)
    $f.StartPosition = 'CenterScreen'
    $f.TopMost = $true
    $f.Padding = New-Pad (P 14)
    $script:Main = $f

    # 위쪽 막대: 항상 위 / 결과 폴더 열기
    $topBar = New-Object CardPanel
    $topBar.S = $script:Scale
    $topBar.Dock = 'Top'; $topBar.Height = P 54
    $topBar.Padding = New-Pad (P 14) (P 8) (P 10) (P 8)
    $chk = New-Toggle '항상 위' $true
    $chk.Dock = 'Left'
    $chk.add_CheckedChanged({ $script:Main.TopMost = $script:TopChk.Checked })
    $script:TopChk = $chk
    $btn = New-Button '최근 결과 폴더'
    $btn.Margin = New-Pad 0
    $btn.Dock = 'Right'
    $btn.add_Click({
        $p = $script:LastOut
        if ($p -and [System.IO.Directory]::Exists($p)) { [void][System.Diagnostics.Process]::Start('explorer.exe', '"' + $p + '"') }
        else { Write-Log '열 수 있는 최근 결과 폴더가 없습니다.' }
    })
    $topBar.Controls.Add($chk); $topBar.Controls.Add($btn)

    # 대기 목록 막대: 마지막으로 받은 항목 + 다시 진행 / 비우기 (항목이 없으면 숨김)
    $qBar = New-Object CardPanel
    $qBar.S = $script:Scale
    $qBar.Dock = 'Top'; $qBar.Height = P 54
    $qBar.Padding = New-Pad (P 14) (P 8) (P 10) (P 8)
    $qLabel = New-Object System.Windows.Forms.Label
    $qLabel.Dock = 'Fill'; $qLabel.AutoSize = $false; $qLabel.TextAlign = 'MiddleLeft'
    $qLabel.AutoEllipsis = $true
    $qLabel.BackColor = [System.Drawing.Color]::White
    $qRun = New-Button '다시 진행' $true
    $qRun.Dock = 'Right'
    $qRun.add_Click({
        if ($script:Busy -or -not $script:Queue) { return }
        $script:Pending = @($script:Queue)
        $script:Busy = $true
        $script:DropTimer.Start()
    })
    $qSep = New-Object System.Windows.Forms.Panel; $qSep.Dock = 'Right'; $qSep.Width = P 8; $qSep.BackColor = [System.Drawing.Color]::White
    $qClear = New-Button '비우기'
    $qClear.Dock = 'Right'
    $qClear.add_Click({ if (-not $script:Busy) { $script:Queue = $null; Update-QueueBar } })
    $qBar.Controls.Add($qLabel); $qBar.Controls.Add($qClear); $qBar.Controls.Add($qSep); $qBar.Controls.Add($qRun)
    # 막대 + 아래 간격(10)을 한 묶음으로 (따로 숨기고 보이면 도킹 순서가 꼬여 간격이 막대 위로 감)
    $qBar.Dock = 'Fill'
    $qWrap = New-Object System.Windows.Forms.Panel
    $qWrap.Dock = 'Top'; $qWrap.Height = $qBar.Height + (P 10)
    $qWrap.Padding = New-Pad 0 0 0 (P 10)
    $qWrap.Controls.Add($qBar)
    $script:QBar = $qBar; $script:QLabel = $qLabel; $script:QWrap = $qWrap
    $script:Queue = $null

    # 드롭 영역
    $zone = New-Object DropZone
    $zone.S = $script:Scale
    $zone.Text = $script:IdleText
    $zone.Dock = 'Fill'
    $zone.Font = New-Object System.Drawing.Font -ArgumentList 'Malgun Gothic', 14
    $script:Zone = $zone

    # 진행 로그 카드
    $logCard = New-Object CardPanel
    $logCard.S = $script:Scale
    $logCard.Dock = 'Bottom'; $logCard.Height = P 190
    $logCard.Padding = New-Pad (P 16) (P 12) (P 12) (P 12)
    $log = New-Object System.Windows.Forms.TextBox
    $log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'; $log.WordWrap = $false
    $log.BorderStyle = 'None'
    $log.Dock = 'Fill'
    $log.Font = $script:FontSmall
    $log.BackColor = [System.Drawing.Color]::White
    $script:LogBox = $log
    $logTitle = New-Object System.Windows.Forms.Label
    $logTitle.Text = '진행 로그'; $logTitle.AutoSize = $false
    $logTitle.Dock = 'Top'; $logTitle.Height = P 26
    $logTitle.TextAlign = 'MiddleLeft'
    $logTitle.Font = $script:FontTitle
    $logCard.Controls.Add($log); $logCard.Controls.Add($logTitle)

    $spTop = New-Object System.Windows.Forms.Panel;    $spTop.Dock = 'Top';    $spTop.Height = P 10
    $spBot = New-Object System.Windows.Forms.Panel;    $spBot.Dock = 'Bottom'; $spBot.Height = P 10

    # 도킹은 나중에 추가한 컨트롤부터 적용됨
    $f.Controls.Add($zone); $f.Controls.Add($spBot); $f.Controls.Add($logCard); $f.Controls.Add($qWrap); $f.Controls.Add($spTop); $f.Controls.Add($topBar)
    $qWrap.Visible = $false

    $zone.add_DragEnter({
        param($s, $e)
        if (-not $script:Busy -and $e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
            $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
            $script:Zone.State = 1
        } else { $e.Effect = [System.Windows.Forms.DragDropEffects]::None }
    })
    $zone.add_DragLeave({ if (-not $script:Busy) { $script:Zone.State = 0 } })
    $zone.add_DragDrop({
        param($s, $e)
        $script:Zone.State = 0
        if ($script:Busy) { Write-Log '처리 중입니다. 끝난 뒤 다시 드롭해 주세요.'; return }
        $script:Pending = @($e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop))
        if ($script:Pending.Count -eq 0) { return }
        $script:Queue = @($script:Pending)   # 새로 드롭하면 대기 목록 교체
        $script:Busy = $true
        $script:DropTimer.Start()   # 드롭 이벤트가 끝난 뒤 대화상자를 띄움 (탐색기 멈춤 방지)
    })

    $t = New-Object System.Windows.Forms.Timer
    $t.Interval = 60
    $t.add_Tick({
        $script:DropTimer.Stop()
        try { Start-Work $script:Pending }
        catch { Show-Error ("처리 중 오류가 발생했습니다.`r`n`r`n" + ($_ | Out-String)) }
        finally {
            $script:Busy = $false
            $script:Zone.State = 0
            Update-QueueBar
        }
    })
    $script:DropTimer = $t

    $msg = '준비 완료.'
    if ($Preview) { $msg += ' [미리보기 모드: 빨간 박스만 표시]' }
    Write-Log $msg
    [System.Windows.Forms.Application]::Run($f)
}

# ---------------- 시작 ----------------
try {
    if ($DropArgs.Count -gt 0) {
        # bat 아이콘에 직접 드롭 → 마지막 설정(없으면 기본값)으로 바로 처리
        try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
        $o = Load-Opts
        if ($null -eq $o) { $o = Copy-Opts $Defaults }
        $script:DropLog = New-Object System.Collections.Generic.List[string]
        Write-Log ('설정: ' + ((Get-Desc $o) -join ' · '))
        Invoke-Batch $DropArgs $o
        # 콘솔 창 없이 실행되므로 결과를 안내창으로 보여줌
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($ln in $script:DropLog) { if ($ln -like '설정:*' -or $ln -like '완료:*' -or $ln -like '*실패*' -or $ln -like '처리할 이미지가 없습니다*') { $lines.Add($ln) } }
        $icon = if ($lines | Where-Object { $_ -like '*실패*' -or $_ -like '처리할 이미지가 없습니다*' }) { 'Warning' } else { 'Information' }
        if ($lines.Count -gt 12) { $lines = $lines.GetRange(0, 12); $lines.Add('...') }
        [void][System.Windows.Forms.MessageBox]::Show(($lines -join "`r`n"), ('명조 이미지 간편 수정 v' + $AppVersion), 'OK', $icon)
    } else {
        Start-Gui
    }
} catch {
    Show-Error ("실행 중 오류가 발생했습니다.`r`n`r`n" + ($_ | Out-String)) -Fatal
}
