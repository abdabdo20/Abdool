param(
    [switch]$NoElevate,
    [ValidateSet('ar','en')][string]$Lang = 'ar',
    [string]$StartCat = 'presets',
    [switch]$SmokeTest,
    [string]$ScreenshotPath = ''
)

$ErrorActionPreference = 'Stop'
$script:ScriptPath = $MyInvocation.MyCommand.Path
$script:ScriptDir  = Split-Path -Parent $script:ScriptPath

# Self-elevate to Administrator unless -NoElevate or -SmokeTest
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdmin) -and -not $NoElevate -and -not $SmokeTest) {
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$script:ScriptPath`" -Lang $Lang"
        exit
    } catch {
        # Continue in limited mode if UAC declined
    }
}

Write-Host 'VoltX v2.0 — Created by Abdool (عبدول) is starting...' -ForegroundColor Cyan

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

$tweaksFile = Join-Path $script:ScriptDir 'Tweaks.ps1'
if (-not (Test-Path $tweaksFile)) {
    throw "Missing required file: $tweaksFile"
}
. $tweaksFile

# ==============================================================================
# Application State
# ==============================================================================
$script:CurrentLang = $Lang
$script:CurrentCat  = $StartCat
$script:CurrentMode = 'apply' # 'apply' | 'undo'
$script:SelectedIds = [System.Collections.Generic.HashSet[string]]::new()
$script:LogLines    = [System.Collections.Generic.List[string]]::new()
$script:IsRunning   = $false
$script:HwInfo      = Get-SystemHardwareInfo
$script:NavButtons  = @{}
$script:CardChecks  = @{}
$script:CardBorders = @{}

function Add-AppLog([string]$Message, [string]$Level = 'INFO') {
    $ts = Get-Date -Format 'HH:mm:ss'
    $line = "[$ts] [$Level] $Message"
    $script:LogLines.Add($line) | Out-Null
    try {
        Add-Content -Path $script:LogPath -Value "$(Get-Date -Format 'yyyy-MM-dd') $line" -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
}

$script:IsAdmin = Test-IsAdmin
Add-AppLog "Started $($script:AppBrand.Name) v$($script:AppBrand.Version) | Admin: $($script:IsAdmin) | RAM: $($script:HwInfo.RamGB) GB | Disk: $($script:HwInfo.DiskType)"

# ==============================================================================
# Localized UI Text Helper
# ==============================================================================
$script:UiText = @{
    ar = @{
        LangToggle      = 'English'
        MemoryLabel     = 'الذاكرة'
        FreeRamBtn      = 'تفريغ الرام الآن'
        SelectRec       = 'تحديد الموصى به'
        Clear           = 'مسح'
        ClearAll        = 'مسح كل الاختيارات'
        Apply           = 'تطبيق'
        Undo            = 'تراجع'
        RestoreFirst    = 'نقطة استعادة أولاً'
        Ready           = 'جاهز'
        Running         = 'جارٍ التنفيذ...'
        Done            = 'اكتمل'
        LogBtn          = 'السجل'
        RunSelectedFmt  = 'تشغيل المحدد ({0})'
        BadgeSafe       = 'آمن'
        BadgeWarn       = 'تحذير'
        DetectedFmt     = 'تم اكتشاف: {0} جيجا رام، نوع قرص النظام: {1}. الموصى به: "{2}". اختر إعداداً جاهزاً حتى يحدد تعديلاته. تكدر تغيّر أي شي بكل قسم.'
        RecSafeBal      = 'آمن ومتوازن" أو "ألعاب كامل'
        RecLowEnd       = 'جهاز ضعيف" أو "آمن ومتوازن'
        AdminWarn       = 'تنبيه: الأداة تعمل بدون صلاحيات المسؤول — بعض التعديلات تحتاج تشغيل كمسؤول.'
        LogTitle        = 'سجل العمليات'
        Copy            = 'نسخ'
        Close           = 'إغلاق'
        CreatingRP      = 'جارٍ إنشاء نقطة استعادة...'
        NothingSelected = 'لم يتم تحديد أي عنصر.'
        PresetApplied   = 'تم تحديد الإعداد الجاهز:'
        FreeRamDone     = 'تم تفريغ الرام!'
    }
    en = @{
        LangToggle      = 'العربية'
        MemoryLabel     = 'Memory'
        FreeRamBtn      = 'Free RAM Now'
        SelectRec       = 'Select Recommended'
        Clear           = 'Clear'
        ClearAll        = 'Clear All Selections'
        Apply           = 'Apply'
        Undo            = 'Undo'
        RestoreFirst    = 'Restore Point First'
        Ready           = 'Ready'
        Running         = 'Running...'
        Done            = 'Done'
        LogBtn          = 'Log'
        RunSelectedFmt  = 'Run Selected ({0})'
        BadgeSafe       = 'Safe'
        BadgeWarn       = 'Warning'
        DetectedFmt     = 'Detected: {0} GB RAM, OS drive: {1}. Recommended: "{2}". Pick a preset to pre-select tweaks. You can customize anything per tab.'
        RecSafeBal      = 'Safe & Balanced" or "Full Gaming'
        RecLowEnd       = 'Low-End PC" or "Safe & Balanced'
        AdminWarn       = 'Warning: Running without Administrator privileges — some tweaks require elevation.'
        LogTitle        = 'Activity Log'
        Copy            = 'Copy'
        Close           = 'Close'
        CreatingRP      = 'Creating restore point...'
        NothingSelected = 'No items selected.'
        PresetApplied   = 'Preset selected:'
        FreeRamDone     = 'RAM trimmed!'
    }
}

$script:UiText.ar.SearchHint   = 'بحث سريع...'
$script:UiText.en.SearchHint   = 'Search tweaks...'
$script:UiText.ar.CreatorBadge = 'تصميم وتطوير: عبدول'
$script:UiText.en.CreatorBadge = 'Created by Abdool'
$script:UiText.ar.LogTitle     = 'سجل العمليات — VoltX v2.0 (تصميم: عبدول)'
$script:UiText.en.LogTitle     = 'Activity Log — VoltX v2.0 (By: Abdool)'
$script:SearchQuery            = ''

function T([string]$Key) {
    return $script:UiText[$script:CurrentLang][$Key]
}

# ==============================================================================
# WPF Main Window XAML (Exact EvaAsu Purple Dark Obsidian Theme)
# ==============================================================================
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="VoltX v2.0 — تصميم وتطوير: عبدول"
        Width="1080" Height="715"
        MinWidth="940" MinHeight="610"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        ResizeMode="CanResizeWithGrip"
        WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI">

    <Window.Resources>
        <!-- Subtle Purple Scrollbar -->
        <Style TargetType="ScrollBar">
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="#091517" Margin="0,4,0,4">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border CornerRadius="3.5" Background="#0F766E" Margin="0,1,0,1"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Custom Rounded Checkbox -->
        <Style x:Key="AbdCheckBox" TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Foreground" Value="#D1EAE7"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box"
                                    Width="20" Height="20"
                                    CornerRadius="5"
                                    Background="#091416"
                                    BorderBrush="#2D6A64"
                                    BorderThickness="1.5"
                                    VerticalAlignment="Center">
                                <Path x:Name="CheckMark"
                                      Data="M 4,10 L 8.2,14 L 15.5,5.5"
                                      Stroke="White"
                                      StrokeThickness="2.2"
                                      StrokeStartLineCap="Round"
                                      StrokeEndLineCap="Round"
                                      StrokeLineJoin="Round"
                                      Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="8,0,0,0"
                                              VerticalAlignment="Center"
                                              RecognizesAccessKey="True"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Box" Property="BorderBrush" Value="#14B8A6"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Box" Property="Background">
                                    <Setter.Value>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#14B8A6" Offset="0"/>
                                            <GradientStop Color="#0D9488" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Setter.Value>
                                </Setter>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#5EEAD4"/>
                                <Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Dark Ghost Pill Button -->
        <Style x:Key="GhostButton" TargetType="Button">
            <Setter Property="Foreground" Value="#CCFBF1"/>
            <Setter Property="Background" Value="#0F2225"/>
            <Setter Property="BorderBrush" Value="#1E4242"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Padding" Value="16,7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bg"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="9"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bg" Property="Background" Value="#132E30"/>
                                <Setter TargetName="Bg" Property="BorderBrush" Value="#0D9488"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bg" Property="Background" Value="#123C38"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bg" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Primary Glowing Purple CTA Button -->
        <Style x:Key="PrimaryPurpleButton" TargetType="Button">
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Padding" Value="24,10"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bg" CornerRadius="12" Padding="{TemplateBinding Padding}" BorderThickness="1" BorderBrush="#5EEAD4">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#14B8A6" Offset="0"/>
                                    <GradientStop Color="#0D9488" Offset="0.55"/>
                                    <GradientStop Color="#047857" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <Border.Effect>
                                <DropShadowEffect Color="#10B981" BlurRadius="16" ShadowDepth="0" Opacity="0.55"/>
                            </Border.Effect>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bg" Property="BorderBrush" Value="#A7F3D0"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bg" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bg" Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Topbar Chrome Icon Button -->
        <Style x:Key="ChromeBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#8BB2AF"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bg" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bg" Property="Background" Value="#142A2C"/>
                                <Setter Property="Foreground" Value="White"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <!-- Outer Rounded Frame with Subtle Shadow -->
    <Border x:Name="RootBorder"
            Margin="10"
            CornerRadius="16"
            BorderBrush="#193D3B"
            BorderThickness="1"
            Background="#060D0E"
            FlowDirection="RightToLeft">
        <Border.Effect>
            <DropShadowEffect Color="#000000" BlurRadius="26" ShadowDepth="4" Opacity="0.65"/>
        </Border.Effect>

        <Grid>
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="236"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- ========================================================== -->
            <!-- SIDEBAR (Right in Arabic RTL, Left in English LTR)         -->
            <!-- ========================================================== -->
            <Border Grid.Column="0"
                    Background="#0A1416"
                    BorderBrush="#142A2C"
                    BorderThickness="0,0,1,0"
                    CornerRadius="15,0,0,15"
                    x:Name="SidebarBorder">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <!-- Brand Header (Draggable) -->
                    <Border x:Name="BrandDragArea" Grid.Row="0" Background="Transparent" Padding="18,22,18,16" Cursor="Arrow">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <!-- Geometric Cyber-Emerald Hexagon 'V' Logo -->
                            <Grid Grid.Column="0" Width="46" Height="46" Margin="0,0,12,0" FlowDirection="LeftToRight">
                                <Polygon Points="23,1 43,12 43,34 23,45 3,34 3,12"
                                         Stroke="#2DD4BF" StrokeThickness="2">
                                    <Polygon.Fill>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#06B6D4" Offset="0"/>
                                            <GradientStop Color="#047857" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Polygon.Fill>
                                    <Polygon.Effect>
                                        <DropShadowEffect Color="#14B8A6" BlurRadius="16" ShadowDepth="0" Opacity="0.7"/>
                                    </Polygon.Effect>
                                </Polygon>
                                <Polygon Points="23,6 38,14.5 38,31.5 23,40 8,31.5 8,14.5"
                                         Fill="#071A19" Stroke="#2DD4BF" StrokeThickness="1.2"/>
                                <TextBlock x:Name="LogoLetter" Text="V" FontSize="21" FontWeight="ExtraBold" Foreground="#ECFDF5"
                                           HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-1,0,0"/>
                            </Grid>

                            <StackPanel Grid.Column="1" VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center" FlowDirection="LeftToRight" HorizontalAlignment="Left">
                                    <TextBlock x:Name="BrandTitleText" Text="VoltX"
                                               FontSize="22" FontWeight="Bold" Foreground="#F0FDFA"/>
                                    <Border CornerRadius="4" Background="#0F2F28" BorderBrush="#14B8A6" BorderThickness="1"
                                            Padding="5,1,5,1" Margin="6,2,0,0" VerticalAlignment="Center">
                                        <TextBlock Text="v2.0" FontSize="9.5" FontWeight="Bold" Foreground="#5EEAD4"/>
                                    </Border>
                                </StackPanel>
                                <TextBlock x:Name="BrandSubText" Text="تصميم وتطوير: عبدول"
                                           FontSize="11" FontWeight="SemiBold" Foreground="#34D399" Margin="0,-1,0,0"
                                           HorizontalAlignment="Left"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- Navigation Tabs -->
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="10,2,10,8">
                        <StackPanel x:Name="NavPanel"/>
                    </ScrollViewer>

                    <!-- Live RAM Widget Card -->
                    <Border Grid.Row="2"
                            Margin="14,6,14,16"
                            Padding="14,12,14,12"
                            CornerRadius="12"
                            Background="#0D1D20"
                            BorderBrush="#1A3538"
                            BorderThickness="1">
                        <StackPanel>
                            <TextBlock x:Name="RamWidgetLabel" Text="الذاكرة"
                                       FontSize="11.5" Foreground="#7FA5A2" Margin="0,0,0,2"/>
                            <TextBlock x:Name="RamWidgetValue" Text="0.0 / 0.0 GB"
                                       FontSize="16" FontWeight="SemiBold" Foreground="#ECFDF5"
                                       FlowDirection="LeftToRight" HorizontalAlignment="Left" Margin="0,0,0,8"/>
                            <!-- Thin Progress Track -->
                            <Grid Height="5" Margin="0,0,0,9">
                                <Border CornerRadius="2.5" Background="#183336"/>
                                <Border x:Name="RamBarFill" CornerRadius="2.5" HorizontalAlignment="Left" Width="40">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                            <GradientStop Color="#0D9488" Offset="0"/>
                                            <GradientStop Color="#5EEAD4" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                </Border>
                            </Grid>
                            <!-- Live Wi-Fi / Network Status Pill -->
                            <Border CornerRadius="7" Background="#091618" BorderBrush="#163437" BorderThickness="1"
                                    Padding="8,4,8,4" Margin="0,0,0,9">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center" FlowDirection="LeftToRight" HorizontalAlignment="Center">
                                    <Ellipse x:Name="NetDot" Width="7" Height="7" Fill="#34D399" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                    <TextBlock x:Name="NetStatusText" Text="Checking..." FontSize="11" Foreground="#CCFBF1" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Border>
                            <Button x:Name="FreeRamSideBtn" Style="{StaticResource GhostButton}"
                                    Content="تفريغ الرام الآن" FontSize="12" Padding="10,7"/>
                        </StackPanel>
                    </Border>
                </Grid>
            </Border>

            <!-- ========================================================== -->
            <!-- MAIN CONTENT AREA                                          -->
            <!-- ========================================================== -->
            <Grid Grid.Column="1" Background="Transparent">
                <Grid.RowDefinitions>
                    <RowDefinition Height="42"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="74"/>
                </Grid.RowDefinitions>

                <!-- Top Custom Window Bar (Draggable) -->
                <Border x:Name="TopBarDragArea" Grid.Row="0" Background="Transparent" Padding="18,8,18,0">
                    <Grid>
                        <Border HorizontalAlignment="Left" VerticalAlignment="Center" CornerRadius="7"
                                Background="#0C1E20" BorderBrush="#193C3B" BorderThickness="1" Padding="10,3,10,3" Margin="8,0,0,0">
                            <TextBlock x:Name="TopCreatorBadge" Text="تصميم وتطوير: عبدول" FontSize="11" FontWeight="SemiBold" Foreground="#5EEAD4"/>
                        </Border>
                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                            <Button x:Name="LangToggleBtn" Style="{StaticResource ChromeBtn}" Content="English" FontSize="12" Margin="0,0,12,0"/>
                            <Button x:Name="MinBtn" Style="{StaticResource ChromeBtn}" Content="—" Width="32" Margin="0,0,4,0"/>
                            <Button x:Name="CloseBtn" Style="{StaticResource ChromeBtn}" Content="×" FontSize="16" Width="32"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- Page Header (Title + Subtitle + Search + Select Recommended / Clear) -->
                <Grid Grid.Row="1" Margin="28,4,28,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel Grid.Column="0">
                        <TextBlock x:Name="PageTitleText" Text="الإعدادات الجاهزة"
                                   FontSize="24" FontWeight="Bold" Foreground="#F0FDFA"/>
                        <TextBlock x:Name="PageSubText" Text=""
                                   FontSize="12.2" Foreground="#7FA5A2" Margin="0,3,0,0" TextWrapping="Wrap"/>
                    </StackPanel>
                    <StackPanel x:Name="HeaderActionsPanel" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Bottom" Margin="14,0,0,2">
                        <Border CornerRadius="9" Background="#0D1D20" BorderBrush="#1E4242" BorderThickness="1"
                                Padding="8,4,8,4" Margin="0,0,8,0" Width="170" VerticalAlignment="Center">
                            <Grid>
                                <TextBox x:Name="SearchBox" Background="Transparent" BorderThickness="0"
                                         Foreground="#ECFDF5" CaretBrush="#5EEAD4" FontSize="12" VerticalAlignment="Center"/>
                                <TextBlock x:Name="SearchPlaceholder" Text="بحث سريع..." FontSize="11.5"
                                           Foreground="#5A8380" VerticalAlignment="Center" IsHitTestVisible="False" Margin="2,0,2,0"/>
                            </Grid>
                        </Border>
                        <Button x:Name="SelectRecBtn" Style="{StaticResource GhostButton}" Content="تحديد الموصى به" Margin="0,0,8,0"/>
                        <Button x:Name="ClearCatBtn" Style="{StaticResource GhostButton}" Content="مسح"/>
                    </StackPanel>
                </Grid>

                <!-- Dynamic Content Area (Scrollable) -->
                <ScrollViewer x:Name="MainScroll" Grid.Row="2"
                              Margin="22,0,22,8"
                              VerticalScrollBarVisibility="Auto"
                              HorizontalScrollBarVisibility="Disabled">
                    <StackPanel x:Name="ContentHost" Margin="6,2,10,12"/>
                </ScrollViewer>

                <!-- Bottom Action Footer Bar -->
                <Border Grid.Row="3"
                        Background="#081214"
                        BorderBrush="#142A2C"
                        BorderThickness="0,1,0,0"
                        CornerRadius="0,0,15,0"
                        Padding="22,0,22,0">
                    <Grid VerticalAlignment="Center">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>

                        <!-- Apply / Undo Segmented Toggle -->
                        <Border Grid.Column="0"
                                CornerRadius="10"
                                Background="#0D1D20"
                                BorderBrush="#193B3D"
                                BorderThickness="1"
                                Padding="3"
                                Margin="0,0,16,0">
                            <StackPanel Orientation="Horizontal">
                                <Button x:Name="ModeApplyBtn" Content="تطبيق" Cursor="Hand"
                                        Foreground="White" FontSize="12.5" FontWeight="SemiBold"
                                        Padding="16,6" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Bg" CornerRadius="7" Padding="{TemplateBinding Padding}">
                                                <Border.Background>
                                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                                        <GradientStop Color="#14B8A6" Offset="0"/>
                                                        <GradientStop Color="#0D9488" Offset="1"/>
                                                    </LinearGradientBrush>
                                                </Border.Background>
                                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="ModeUndoBtn" Content="تراجع" Cursor="Hand"
                                        Foreground="#8BB2AF" FontSize="12.5" FontWeight="Normal"
                                        Padding="16,6" BorderThickness="0" Background="Transparent">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Bg" CornerRadius="7" Padding="{TemplateBinding Padding}" Background="{TemplateBinding Background}">
                                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                            </StackPanel>
                        </Border>

                        <!-- Create Restore Point First Checkbox -->
                        <CheckBox x:Name="RestorePointChk" Grid.Column="1"
                                  Style="{StaticResource AbdCheckBox}"
                                  Content="نقطة استعادة أولاً"
                                  IsChecked="True"
                                  FontSize="12.5"
                                  Margin="0,0,22,0"/>

                        <!-- Progress Bar + Status -->
                        <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,18,0">
                            <TextBlock x:Name="StatusText" Text="جاهز" FontSize="11.5" Foreground="#8BB2AF" Margin="0,0,0,5"/>
                            <Grid Height="5">
                                <Border CornerRadius="2.5" Background="#152E30"/>
                                <Border x:Name="RunProgressFill" CornerRadius="2.5" HorizontalAlignment="Left" Width="0">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                            <GradientStop Color="#0D9488" Offset="0"/>
                                            <GradientStop Color="#5EEAD4" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                </Border>
                            </Grid>
                        </StackPanel>

                        <!-- Log Button -->
                        <Button x:Name="LogBtn" Grid.Column="3"
                                Style="{StaticResource GhostButton}"
                                Content="السجل" Padding="18,9" Margin="0,0,10,0"/>

                        <!-- Run Selected Primary Button -->
                        <Button x:Name="RunBtn" Grid.Column="4"
                                Style="{StaticResource PrimaryPurpleButton}"
                                Content="تشغيل المحدد (0)" MinWidth="156"/>
                    </Grid>
                </Border>
            </Grid>
        </Grid>
    </Border>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Grab Controls
$c = @{}
foreach ($n in @(
    'RootBorder','SidebarBorder','BrandDragArea','BrandTitleText','BrandSubText','LogoLetter',
    'TopBarDragArea','TopCreatorBadge','NavPanel','RamWidgetLabel','RamWidgetValue','RamBarFill','NetDot','NetStatusText','FreeRamSideBtn',
    'LangToggleBtn','MinBtn','CloseBtn','PageTitleText','PageSubText','HeaderActionsPanel','SearchBox','SearchPlaceholder',
    'SelectRecBtn','ClearCatBtn','MainScroll','ContentHost','ModeApplyBtn','ModeUndoBtn',
    'RestorePointChk','StatusText','RunProgressFill','LogBtn','RunBtn'
)) {
    $c[$n] = $window.FindName($n)
}

$c.BrandTitleText.Text = 'VoltX'
$c.BrandSubText.Text   = 'تصميم وتطوير: عبدول'
$window.Title          = 'VoltX v2.0 — تصميم وتطوير: عبدول'

# Brushes
function New-Brush([string]$Hex) {
    return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($Hex)
}
$brCardBg        = New-Brush '#0D1B1E'
$brCardBgHover   = New-Brush '#12262A'
$brCardBgSel     = New-Brush '#0F2A2B'
$brCardBorder    = New-Brush '#1A3538'
$brCardBorderSel = New-Brush '#10B981'
$brNavActiveBg   = New-Brush '#103230'
$brNavText       = New-Brush '#93B8B5'
$brNavTextActive = New-Brush '#FFFFFF'
$brDotIdle       = New-Brush '#3B6E6B'
$brDotActive     = New-Brush '#6EE7B7'
$brSafeBg        = New-Brush '#0F2F28'
$brSafeFg        = New-Brush '#6EE7B7'
$brWarnBg        = New-Brush '#332410'
$brWarnFg        = New-Brush '#FBBF24'
$brTitleFg       = New-Brush '#ECFDF5'
$brDescFg        = New-Brush '#82A6A3'
$brPresetAccent  = New-Brush '#34D399'

$brPurpleGrad = New-Object System.Windows.Media.LinearGradientBrush
$brPurpleGrad.StartPoint = New-Object System.Windows.Point(0,0)
$brPurpleGrad.EndPoint   = New-Object System.Windows.Point(1,1)
$brPurpleGrad.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#14B8A6')), 0))
$brPurpleGrad.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#0D9488')), 1))

# ==============================================================================
# UI Helpers (Nav, Mode Toggle, Selection Counter, Card Rendering)
# ==============================================================================
function Update-ModeVisuals {
    $applyBg = $c.ModeApplyBtn.Template.FindName('Bg', $c.ModeApplyBtn)
    $undoBg  = $c.ModeUndoBtn.Template.FindName('Bg', $c.ModeUndoBtn)
    if ($script:CurrentMode -eq 'apply') {
        if ($applyBg) { $applyBg.Background = $brPurpleGrad }
        $c.ModeApplyBtn.Foreground = [System.Windows.Media.Brushes]::White
        $c.ModeApplyBtn.FontWeight = 'SemiBold'
        if ($undoBg) { $undoBg.Background = [System.Windows.Media.Brushes]::Transparent }
        $c.ModeUndoBtn.Foreground = New-Brush '#8BB2AF'
        $c.ModeUndoBtn.FontWeight = 'Normal'
    } else {
        if ($undoBg) { $undoBg.Background = $brPurpleGrad }
        $c.ModeUndoBtn.Foreground = [System.Windows.Media.Brushes]::White
        $c.ModeUndoBtn.FontWeight = 'SemiBold'
        if ($applyBg) { $applyBg.Background = [System.Windows.Media.Brushes]::Transparent }
        $c.ModeApplyBtn.Foreground = New-Brush '#8BB2AF'
        $c.ModeApplyBtn.FontWeight = 'Normal'
    }
}

function Update-RunCount {
    $cnt = $script:SelectedIds.Count
    $c.RunBtn.Content = (T 'RunSelectedFmt') -f $cnt
}

function Update-NavVisuals {
    foreach ($cat in $script:Categories) {
        $btn = $script:NavButtons[$cat.Id]
        if (-not $btn) { continue }
        $isActive = ($cat.Id -eq $script:CurrentCat)
        $bg  = $btn.Tag.Border
        $dot = $btn.Tag.Dot
        $txt = $btn.Tag.Text
        $txt.Text = if ($script:CurrentLang -eq 'ar') { $cat.Ar } else { $cat.En }
        if ($isActive) {
            $bg.Background = $brNavActiveBg
            $dot.Fill = $brDotActive
            $txt.Foreground = $brNavTextActive
            $txt.FontWeight = 'SemiBold'
        } else {
            $bg.Background = [System.Windows.Media.Brushes]::Transparent
            $dot.Fill = $brDotIdle
            $txt.Foreground = $brNavText
            $txt.FontWeight = 'Normal'
        }
    }
}

function Build-SidebarNav {
    $c.NavPanel.Children.Clear()
    $script:NavButtons.Clear()

    foreach ($cat in $script:Categories) {
        $catId = $cat.Id

        $b = New-Object System.Windows.Controls.Border
        $b.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $b.Padding = New-Object System.Windows.Thickness(12, 9, 12, 9)
        $b.Margin  = New-Object System.Windows.Thickness(0, 1.5, 0, 1.5)
        $b.Cursor  = [System.Windows.Input.Cursors]::Hand
        $b.Background = [System.Windows.Media.Brushes]::Transparent

        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Orientation = 'Horizontal'
        $sp.VerticalAlignment = 'Center'

        # Small diamond indicator matching screenshot
        $dot = New-Object System.Windows.Shapes.Rectangle
        $dot.Width = 4.5
        $dot.Height = 4.5
        $dot.Fill = $brDotIdle
        $dot.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
        $dot.RenderTransform = New-Object System.Windows.Media.RotateTransform(45)
        $dot.Margin = New-Object System.Windows.Thickness(0, 0, 10, 0)
        $dot.VerticalAlignment = 'Center'

        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = if ($script:CurrentLang -eq 'ar') { $cat.Ar } else { $cat.En }
        $tb.FontSize = 12.5
        $tb.Foreground = $brNavText
        $tb.VerticalAlignment = 'Center'

        $sp.Children.Add($dot) | Out-Null
        $sp.Children.Add($tb) | Out-Null
        $b.Child = $sp
        $b.Tag = @{ Id = $catId; Border = $b; Dot = $dot; Text = $tb }

        $b.Add_MouseEnter({
            param($s, $e)
            if ($s.Tag.Id -ne $script:CurrentCat) {
                $s.Background = New-Brush '#0F2A2B'
            }
        })
        $b.Add_MouseLeave({
            param($s, $e)
            if ($s.Tag.Id -ne $script:CurrentCat) {
                $s.Background = [System.Windows.Media.Brushes]::Transparent
            }
        })
        $b.Add_MouseLeftButtonUp({
            param($s, $e)
            $script:CurrentCat = $s.Tag.Id
            Render-Page
        })

        $script:NavButtons[$catId] = $b
        $c.NavPanel.Children.Add($b) | Out-Null
    }
    Update-NavVisuals
}

function Set-CardSelectedVisual([string]$TweakId, [bool]$Selected) {
    if ($script:CardBorders.ContainsKey($TweakId)) {
        $bd = $script:CardBorders[$TweakId]
        $bd.BorderBrush = if ($Selected) { $brCardBorderSel } else { $brCardBorder }
        $bd.Background  = if ($Selected) { $brCardBgSel } else { $brCardBg }
    }
}

function Render-PresetsPage {
    $c.HeaderActionsPanel.Visibility = 'Collapsed'

    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 2
    $grid.Margin = New-Object System.Windows.Thickness(0, 2, 0, 8)

    foreach ($preset in $script:Presets) {
        $pRef = $preset
        $card = New-Object System.Windows.Controls.Border
        $card.CornerRadius = New-Object System.Windows.CornerRadius(12)
        $card.Background = $brCardBg
        $card.BorderBrush = $brCardBorder
        $card.BorderThickness = New-Object System.Windows.Thickness(1)
        $card.Padding = New-Object System.Windows.Thickness(16, 10, 16, 10)
        $card.Margin  = New-Object System.Windows.Thickness(5)
        $card.Cursor  = [System.Windows.Input.Cursors]::Hand
        $card.Tag     = $pRef

        $sp = New-Object System.Windows.Controls.StackPanel
        $title = New-Object System.Windows.Controls.TextBlock
        $title.Text = if ($script:CurrentLang -eq 'ar') { $pRef.NameAr } else { $pRef.NameEn }
        $title.FontSize = 16
        $title.FontWeight = 'SemiBold'
        $title.Foreground = $brTitleFg
        $title.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $desc = New-Object System.Windows.Controls.TextBlock
        $desc.Text = if ($script:CurrentLang -eq 'ar') { $pRef.DescAr } else { $pRef.DescEn }
        $desc.FontSize = 12
        $desc.Foreground = $brDescFg
        $desc.TextWrapping = 'Wrap'
        $desc.LineHeight = 17.5

        $sp.Children.Add($title) | Out-Null
        $sp.Children.Add($desc) | Out-Null
        $card.Child = $sp

        $card.Add_MouseEnter({
            param($s, $e)
            $s.Background  = $brCardBgHover
            $s.BorderBrush = $brCardBorderSel
        })
        $card.Add_MouseLeave({
            param($s, $e)
            $s.Background  = $brCardBg
            $s.BorderBrush = $brCardBorder
        })
        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            $p = $s.Tag
            $script:SelectedIds.Clear()
            foreach ($tid in $p.Tweaks) { $script:SelectedIds.Add($tid) | Out-Null }
            Update-RunCount
            $pName = if ($script:CurrentLang -eq 'ar') { $p.NameAr } else { $p.NameEn }
            $c.StatusText.Text = "$(T 'PresetApplied') $pName ($($p.Tweaks.Count))"
            Add-AppLog "Preset '$($p.NameEn)' applied ($($p.Tweaks.Count) tweaks selected)."
        })

        $grid.Children.Add($card) | Out-Null
    }

    $c.ContentHost.Children.Add($grid) | Out-Null

    # Hardware Detection Info Line
    $recName = if ($script:HwInfo.RamGB -le 8) { T 'RecLowEnd' } else { T 'RecSafeBal' }
    $info = New-Object System.Windows.Controls.TextBlock
    $info.Text = (T 'DetectedFmt') -f $script:HwInfo.RamGB, $script:HwInfo.DiskType, $recName
    $info.FontSize = 12.2
    $info.Foreground = $brPresetAccent
    $info.TextWrapping = 'Wrap'
    $info.Margin = New-Object System.Windows.Thickness(6, 8, 6, 10)
    $c.ContentHost.Children.Add($info) | Out-Null

    # Clear All Selections Button
    $clearAllBtn = New-Object System.Windows.Controls.Button
    $clearAllBtn.Style = $window.FindResource('GhostButton')
    $clearAllBtn.Content = T 'ClearAll'
    $clearAllBtn.HorizontalAlignment = 'Left'
    $clearAllBtn.Margin = New-Object System.Windows.Thickness(6, 0, 6, 0)
    $clearAllBtn.Padding = New-Object System.Windows.Thickness(20, 8, 20, 8)
    $clearAllBtn.Add_Click({
        $script:SelectedIds.Clear()
        Update-RunCount
        $c.StatusText.Text = T 'Ready'
    })
    $c.ContentHost.Children.Add($clearAllBtn) | Out-Null

    if (-not $script:IsAdmin) {
        $warn = New-Object System.Windows.Controls.TextBlock
        $warn.Text = T 'AdminWarn'
        $warn.FontSize = 11.5
        $warn.Foreground = $brWarnFg
        $warn.Margin = New-Object System.Windows.Thickness(6, 10, 6, 0)
        $warn.TextWrapping = 'Wrap'
        $c.ContentHost.Children.Add($warn) | Out-Null
    }
}

function Set-TweakSelection {
    param($ItemObj, [bool]$NewState)
    $id = $ItemObj.Id
    if ($NewState) {
        if ($ItemObj.Group) {
            $peers = $script:Tweaks | Where-Object { $_.Group -eq $ItemObj.Group -and $_.Id -ne $id }
            foreach ($p in $peers) {
                $script:SelectedIds.Remove($p.Id) | Out-Null
                if ($script:CardChecks.ContainsKey($p.Id)) {
                    $script:CardChecks[$p.Id].IsChecked = $false
                    Set-CardSelectedVisual $p.Id $false
                }
            }
        }
        $script:SelectedIds.Add($id) | Out-Null
    } else {
        $script:SelectedIds.Remove($id) | Out-Null
    }
    Set-CardSelectedVisual $id $NewState
    Update-RunCount
}

function Render-TweakListPage([string]$CategoryId) {
    $c.HeaderActionsPanel.Visibility = 'Visible'
    $q = if ($script:SearchQuery) { $script:SearchQuery.Trim() } else { '' }
    if ($q) {
        $items = $script:Tweaks | Where-Object {
            $_.NameAr -like "*$q*" -or $_.NameEn -like "*$q*" -or $_.DescAr -like "*$q*" -or $_.DescEn -like "*$q*"
        }
    } else {
        $items = $script:Tweaks | Where-Object { $_.Cat -eq $CategoryId }
    }
    $script:CardChecks.Clear()
    $script:CardBorders.Clear()

    foreach ($t in $items) {
        $tRef = $t
        $isChecked = $script:SelectedIds.Contains($tRef.Id)

        $card = New-Object System.Windows.Controls.Border
        $card.CornerRadius = New-Object System.Windows.CornerRadius(10)
        $card.Background = if ($isChecked) { $brCardBgSel } else { $brCardBg }
        $card.BorderBrush = if ($isChecked) { $brCardBorderSel } else { $brCardBorder }
        $card.BorderThickness = New-Object System.Windows.Thickness(1)
        $card.Padding = New-Object System.Windows.Thickness(16, 10, 16, 10)
        $card.Margin  = New-Object System.Windows.Thickness(0, 0, 0, 6)
        $card.Cursor  = [System.Windows.Input.Cursors]::Hand
        $card.Tag     = $tRef

        $row = New-Object System.Windows.Controls.Grid
        $col0 = New-Object System.Windows.Controls.ColumnDefinition; $col0.Width = 'Auto'
        $col1 = New-Object System.Windows.Controls.ColumnDefinition; $col1.Width = '*'
        $row.ColumnDefinitions.Add($col0)
        $row.ColumnDefinitions.Add($col1)

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.Style = $window.FindResource('AbdCheckBox')
        $chk.IsChecked = $isChecked
        $chk.VerticalAlignment = 'Center'
        $chk.Margin = New-Object System.Windows.Thickness(0, 0, 14, 0)
        $chk.Tag = $tRef
        [System.Windows.Controls.Grid]::SetColumn($chk, 0)

        $textStack = New-Object System.Windows.Controls.StackPanel
        $textStack.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($textStack, 1)

        # Title + optional Safe/Warning badge
        $titleRow = New-Object System.Windows.Controls.WrapPanel
        $titleRow.VerticalAlignment = 'Center'

        $titleTb = New-Object System.Windows.Controls.TextBlock
        $titleTb.Text = if ($script:CurrentLang -eq 'ar') { $tRef.NameAr } else { $tRef.NameEn }
        $titleTb.FontSize = 13.5
        $titleTb.FontWeight = 'SemiBold'
        $titleTb.Foreground = $brTitleFg
        $titleTb.VerticalAlignment = 'Center'
        if ($CategoryId -eq 'apps') { $titleTb.FlowDirection = 'LeftToRight' }
        $titleRow.Children.Add($titleTb) | Out-Null

        if ($tRef.Badge -eq 'safe' -or $tRef.Badge -eq 'warn') {
            $badge = New-Object System.Windows.Controls.Border
            $badge.CornerRadius = New-Object System.Windows.CornerRadius(5)
            $badge.Padding = New-Object System.Windows.Thickness(8, 2, 8, 2)
            $badge.Margin  = New-Object System.Windows.Thickness(8, 0, 8, 0)
            $badge.VerticalAlignment = 'Center'
            $badge.Background = if ($tRef.Badge -eq 'safe') { $brSafeBg } else { $brWarnBg }

            $bt = New-Object System.Windows.Controls.TextBlock
            $bt.Text = if ($tRef.Badge -eq 'safe') { T 'BadgeSafe' } else { T 'BadgeWarn' }
            $bt.FontSize = 10.5
            $bt.FontWeight = 'SemiBold'
            $bt.Foreground = if ($tRef.Badge -eq 'safe') { $brSafeFg } else { $brWarnFg }
            $badge.Child = $bt
            $titleRow.Children.Add($badge) | Out-Null
        }

        $descTb = New-Object System.Windows.Controls.TextBlock
        $descTb.Text = if ($script:CurrentLang -eq 'ar') { $tRef.DescAr } else { $tRef.DescEn }
        $descTb.FontSize = 11.8
        $descTb.Foreground = $brDescFg
        $descTb.TextWrapping = 'Wrap'
        $descTb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        if ($CategoryId -eq 'apps') { $descTb.FlowDirection = 'LeftToRight'; $descTb.HorizontalAlignment = 'Left' }

        $textStack.Children.Add($titleRow) | Out-Null
        $textStack.Children.Add($descTb) | Out-Null

        $row.Children.Add($chk) | Out-Null
        $row.Children.Add($textStack) | Out-Null
        $card.Child = $row

        $script:CardChecks[$tRef.Id] = $chk
        $script:CardBorders[$tRef.Id] = $card

        $toggleHandler = {
            param($itemObj, [bool]$newState)
            $id = $itemObj.Id
            if ($newState) {
                # Mutual exclusivity group (e.g., Cloudflare DNS vs Google DNS)
                if ($itemObj.Group) {
                    $peers = $script:Tweaks | Where-Object { $_.Group -eq $itemObj.Group -and $_.Id -ne $id }
                    foreach ($p in $peers) {
                        $script:SelectedIds.Remove($p.Id) | Out-Null
                        if ($script:CardChecks.ContainsKey($p.Id)) {
                            $script:CardChecks[$p.Id].IsChecked = $false
                            Set-CardSelectedVisual $p.Id $false
                        }
                    }
                }
                $script:SelectedIds.Add($id) | Out-Null
            } else {
                $script:SelectedIds.Remove($id) | Out-Null
            }
            Set-CardSelectedVisual $id $newState
            Update-RunCount
        }

        $chk.Add_Checked({
            param($s, $e)
            Set-TweakSelection -ItemObj $s.Tag -NewState $true
        })
        $chk.Add_Unchecked({
            param($s, $e)
            Set-TweakSelection -ItemObj $s.Tag -NewState $false
        })

        # Clicking anywhere on the card toggles its checkbox
        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            if ($e.OriginalSource -is [System.Windows.Controls.CheckBox]) { return }
            $id = $s.Tag.Id
            if ($script:CardChecks.ContainsKey($id)) {
                $cb = $script:CardChecks[$id]
                $cb.IsChecked = -not [bool]$cb.IsChecked
            }
        })
        $card.Add_MouseEnter({
            param($s, $e)
            $s.BorderBrush = $brCardBorderSel
        })
        $card.Add_MouseLeave({
            param($s, $e)
            $id = $s.Tag.Id
            $s.BorderBrush = if ($script:SelectedIds.Contains($id)) { $brCardBorderSel } else { $brCardBorder }
        })

        $c.ContentHost.Children.Add($card) | Out-Null
    }
}

function Render-Page {
    $cat = $script:Categories | Where-Object { $_.Id -eq $script:CurrentCat } | Select-Object -First 1
    if ($cat) {
        $c.PageTitleText.Text = if ($script:CurrentLang -eq 'ar') { $cat.Ar } else { $cat.En }
        $c.PageSubText.Text   = if ($script:CurrentLang -eq 'ar') { $cat.SubAr } else { $cat.SubEn }
    }
    $c.ContentHost.Children.Clear()
    if ($script:CurrentCat -eq 'presets') {
        Render-PresetsPage
    } else {
        Render-TweakListPage -CategoryId $script:CurrentCat
    }
    $c.MainScroll.ScrollToTop()
    Update-NavVisuals
}

function Apply-Language {
    $isAr = ($script:CurrentLang -eq 'ar')
    $c.RootBorder.FlowDirection = if ($isAr) { 'RightToLeft' } else { 'LeftToRight' }
    $c.SidebarBorder.BorderThickness = if ($isAr) {
        New-Object System.Windows.Thickness(0, 0, 1, 0)
    } else {
        New-Object System.Windows.Thickness(0, 0, 1, 0)
    }
    $c.SidebarBorder.CornerRadius = New-Object System.Windows.CornerRadius(15, 0, 0, 15)

    $c.BrandTitleText.Text          = 'VoltX'
    $c.BrandSubText.Text            = T 'CreatorBadge'
    $c.TopCreatorBadge.Text         = T 'CreatorBadge'
    $c.LogoLetter.Text              = 'V'
    $c.BrandTitleText.FlowDirection = 'LeftToRight'
    $c.BrandSubText.FlowDirection   = if ($isAr) { 'RightToLeft' } else { 'LeftToRight' }
    $c.SearchPlaceholder.Text       = T 'SearchHint'
    $c.LangToggleBtn.Content        = T 'LangToggle'
    $c.RamWidgetLabel.Text     = T 'MemoryLabel'
    $c.FreeRamSideBtn.Content  = T 'FreeRamBtn'
    $c.SelectRecBtn.Content    = T 'SelectRec'
    $c.ClearCatBtn.Content     = T 'Clear'
    $c.ModeApplyBtn.Content    = T 'Apply'
    $c.ModeUndoBtn.Content     = T 'Undo'
    $c.RestorePointChk.Content = T 'RestoreFirst'
    $c.LogBtn.Content          = T 'LogBtn'
    if (-not $script:IsRunning) {
        $c.StatusText.Text = T 'Ready'
    }
    Update-RunCount
    Update-ModeVisuals
    Render-Page
}

# ==============================================================================
# Live RAM Monitor Timer
# ==============================================================================
function Update-RamWidget {
    $m = Get-MemoryStats
    $c.RamWidgetValue.Text = "{0:0.0} / {1:0.0} GB" -f $m.UsedGB, $m.TotalGB
    $trackWidth = 178.0
    $c.RamBarFill.Width = [math]::Max(4, ($m.Percent / 100.0) * $trackWidth)
}

function Update-NetWidget {
    $n = Get-LiveNetworkSummary
    $c.NetStatusText.Text = $n.Label
    $c.NetDot.Fill = switch ($n.Mode) {
        'Wi-Fi'    { New-Brush '#34D399' }
        'Ethernet' { New-Brush '#22D3EE' }
        default    { New-Brush '#F87171' }
    }
}

$ramTimer = New-Object System.Windows.Threading.DispatcherTimer
$ramTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:NetTickCount = 0
$ramTimer.Add_Tick({
    Update-RamWidget
    $script:NetTickCount++
    if ($script:NetTickCount -ge 5) {
        $script:NetTickCount = 0
        Update-NetWidget
    }
})

# ==============================================================================
# Log Modal Dialog
# ==============================================================================
function Show-LogModal {
    $isAr = ($script:CurrentLang -eq 'ar')
    $fd = if ($isAr) { 'RightToLeft' } else { 'LeftToRight' }
    [xml]$logXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$(T 'LogTitle')" Width="760" Height="480"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI">
    <Border CornerRadius="14" Background="#091416" BorderBrush="#1F4D48" BorderThickness="1" FlowDirection="$fd" Margin="8">
        <Border.Effect>
            <DropShadowEffect Color="#000000" BlurRadius="22" ShadowDepth="4" Opacity="0.7"/>
        </Border.Effect>
        <Grid Margin="18">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock Grid.Row="0" Text="$(T 'LogTitle')" FontSize="18" FontWeight="Bold" Foreground="#ECFDF5" Margin="0,0,0,12"/>
            <TextBox x:Name="LogBox" Grid.Row="1" IsReadOnly="True" VerticalScrollBarVisibility="Auto"
                     HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap"
                     Background="#050B0C" Foreground="#CBEAE6" BorderBrush="#1A3538" BorderThickness="1"
                     FontFamily="Consolas" FontSize="12" Padding="10" FlowDirection="LeftToRight"/>
            <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
                <Button x:Name="CopyBtn" Content="$(T 'Copy')" Margin="0,0,8,0" Padding="16,7" Background="#103230" Foreground="#A7F3D0" BorderBrush="#0F766E" BorderThickness="1" Cursor="Hand"/>
                <Button x:Name="CloseLogBtn" Content="$(T 'Close')" Padding="18,7" Background="#0D9488" Foreground="White" BorderThickness="0" Cursor="Hand"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
"@
    $lr = New-Object System.Xml.XmlNodeReader $logXaml
    $lw = [Windows.Markup.XamlReader]::Load($lr)
    $lw.Owner = $window
    $script:ActiveLogBox = $lw.FindName('LogBox'); $script:ActiveLogWin = $lw
    $script:ActiveLogBox.Text = ($script:LogLines -join "`r`n")
    $script:ActiveLogBox.ScrollToEnd()
    $lw.FindName('CopyBtn').Add_Click({
        if ($script:ActiveLogBox) { [System.Windows.Clipboard]::SetText($script:ActiveLogBox.Text) }
    })
    $lw.FindName('CloseLogBtn').Add_Click({ if ($script:ActiveLogWin) { $script:ActiveLogWin.Close() } })
    $lw.ShowDialog() | Out-Null
}

# ==============================================================================
# Async Execution Engine (Runspace + DispatcherTimer)
# ==============================================================================
$script:ExecState = [hashtable]::Synchronized(@{
    Queue     = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))
    Done      = $false
    Progress  = 0
    Status    = ''
})
$script:ExecTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ExecTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:ActiveRunspace = $null
$script:ActivePS = $null
$script:ActiveAsync = $null

$script:ExecTimer.Add_Tick({
    while ($script:ExecState.Queue.Count -gt 0) {
        $msg = $script:ExecState.Queue.Dequeue()
        if ($msg.Log) { Add-AppLog $msg.Log $msg.Level }
        if ($msg.Status) { $c.StatusText.Text = $msg.Status }
        if ($null -ne $msg.Progress) {
            $barParent = $c.RunProgressFill.Parent
            $w = if ($barParent.ActualWidth -gt 0) { $barParent.ActualWidth } else { 200 }
            $c.RunProgressFill.Width = ($msg.Progress / 100.0) * $w
        }
    }
    if ($script:ExecState.Done) {
        $script:ExecTimer.Stop()
        try {
            if ($script:ActivePS) { $script:ActivePS.EndInvoke($script:ActiveAsync) | Out-Null; $script:ActivePS.Dispose() }
            if ($script:ActiveRunspace) { $script:ActiveRunspace.Close(); $script:ActiveRunspace.Dispose() }
        } catch {}
        $script:IsRunning = $false
        $c.RunBtn.IsEnabled = $true
        $c.ModeApplyBtn.IsEnabled = $true
        $c.ModeUndoBtn.IsEnabled = $true
        $c.FreeRamSideBtn.IsEnabled = $true
        Update-RamWidget
        $c.StatusText.Text = if ($script:ExecState.Status) { $script:ExecState.Status } else { T 'Done' }
    }
})

function Start-SelectedExecution {
    if ($script:IsRunning) { return }
    if ($script:SelectedIds.Count -eq 0) {
        $c.StatusText.Text = T 'NothingSelected'
        return
    }

    $ids = @($script:SelectedIds)
    $mode = $script:CurrentMode
    $doRestore = ([bool]$c.RestorePointChk.IsChecked -and $mode -eq 'apply')
    $tweaksPath = Join-Path $script:ScriptDir 'Tweaks.ps1'
    $appScript = $script:ScriptPath

    $script:IsRunning = $true
    $c.RunBtn.IsEnabled = $false
    $c.ModeApplyBtn.IsEnabled = $false
    $c.ModeUndoBtn.IsEnabled = $false
    $c.FreeRamSideBtn.IsEnabled = $false
    $c.RunProgressFill.Width = 0
    $c.StatusText.Text = T 'Running'

    $script:ExecState.Queue.Clear()
    $script:ExecState.Done = $false
    $script:ExecState.Status = ''

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('Sync', $script:ExecState)
    $rs.SessionStateProxy.SetVariable('Ids', $ids)
    $rs.SessionStateProxy.SetVariable('Mode', $mode)
    $rs.SessionStateProxy.SetVariable('DoRestore', $doRestore)
    $rs.SessionStateProxy.SetVariable('TweaksPath', $tweaksPath)
    $rs.SessionStateProxy.SetVariable('AppScript', $appScript)
    $rs.SessionStateProxy.SetVariable('CurLang', $script:CurrentLang)

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $null = $ps.AddScript({
        try {
            . $TweaksPath
            $total = $Ids.Count + $(if ($DoRestore) { 1 } else { 0 })
            $step = 0

            if ($DoRestore) {
                $Sync.Queue.Enqueue(@{ Status = $(if ($CurLang -eq 'ar') { 'جارٍ إنشاء نقطة استعادة...' } else { 'Creating restore point...' }); Progress = 2; Log = 'Creating System Restore Point...'; Level = 'INFO' })
                try {
                    $rpMsg = Invoke-RestorePointCreate
                    $Sync.Queue.Enqueue(@{ Log = $rpMsg; Level = 'OK' })
                } catch {
                    $Sync.Queue.Enqueue(@{ Log = "Restore point warning: $($_.Exception.Message)"; Level = 'WARN' })
                }
                $step++
            }

            $okCount = 0; $errCount = 0
            foreach ($id in $Ids) {
                $meta = $script:Tweaks | Where-Object { $_.Id -eq $id } | Select-Object -First 1
                $label = if ($meta) { if ($CurLang -eq 'ar') { $meta.NameAr } else { $meta.NameEn } } else { $id }
                $pct = [math]::Round(($step / [math]::Max(1, $total)) * 100)
                $Sync.Queue.Enqueue(@{ Status = "$label"; Progress = $pct; Log = "[$($Mode.ToUpper())] $id ($label)"; Level = 'INFO' })
                try {
                    $res = Invoke-AbdTweak -Id $id -Mode $Mode -AppScriptPath $AppScript
                    $Sync.Queue.Enqueue(@{ Log = "  -> $res"; Level = 'OK' })
                    $okCount++
                } catch {
                    $Sync.Queue.Enqueue(@{ Log = "  -> ERROR: $($_.Exception.Message)"; Level = 'ERR' })
                    $errCount++
                }
                $step++
            }

            $doneMsg = if ($CurLang -eq 'ar') { "اكتمل: $okCount نجح، $errCount أخطاء" } else { "Done: $okCount succeeded, $errCount errors" }
            $Sync.Queue.Enqueue(@{ Progress = 100; Status = $doneMsg; Log = $doneMsg; Level = 'INFO' })
            $Sync.Status = $doneMsg
        } catch {
            $Sync.Queue.Enqueue(@{ Log = "Fatal runner error: $($_.Exception.Message)"; Level = 'ERR' })
            $Sync.Status = "Error: $($_.Exception.Message)"
        } finally {
            $Sync.Done = $true
        }
    })

    $script:ActiveRunspace = $rs
    $script:ActivePS = $ps
    $script:ActiveAsync = $ps.BeginInvoke()
    $script:ExecTimer.Start()
}

# ==============================================================================
# Event Wiring
# ==============================================================================
$c.CloseBtn.Add_Click({ $window.Close() })
$c.MinBtn.Add_Click({ $window.WindowState = 'Minimized' })
$c.TopBarDragArea.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ButtonState -eq 'Pressed') { $window.DragMove() } })
$c.BrandDragArea.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ButtonState -eq 'Pressed') { $window.DragMove() } })

$c.LangToggleBtn.Add_Click({
    $script:CurrentLang = if ($script:CurrentLang -eq 'ar') { 'en' } else { 'ar' }
    Apply-Language
})

$c.ModeApplyBtn.Add_Click({
    $script:CurrentMode = 'apply'
    Update-ModeVisuals
})
$c.ModeUndoBtn.Add_Click({
    $script:CurrentMode = 'undo'
    Update-ModeVisuals
})

$c.SelectRecBtn.Add_Click({
    $recs = $script:Tweaks | Where-Object { $_.Cat -eq $script:CurrentCat -and $_.Rec }
    foreach ($r in $recs) {
        $script:SelectedIds.Add($r.Id) | Out-Null
        if ($script:CardChecks.ContainsKey($r.Id)) {
            $script:CardChecks[$r.Id].IsChecked = $true
            Set-CardSelectedVisual $r.Id $true
        }
    }
    Update-RunCount
})

$c.ClearCatBtn.Add_Click({
    $items = $script:Tweaks | Where-Object { $_.Cat -eq $script:CurrentCat }
    foreach ($it in $items) {
        $script:SelectedIds.Remove($it.Id) | Out-Null
        if ($script:CardChecks.ContainsKey($it.Id)) {
            $script:CardChecks[$it.Id].IsChecked = $false
            Set-CardSelectedVisual $it.Id $false
        }
    }
    Update-RunCount
})

$c.FreeRamSideBtn.Add_Click({
    $msg = Invoke-FreeRam
    Add-AppLog $msg 'OK'
    $c.StatusText.Text = T 'FreeRamDone'
    Update-RamWidget
})

$c.SearchBox.Add_TextChanged({
    $script:SearchQuery = $c.SearchBox.Text
    $c.SearchPlaceholder.Visibility = if ([string]::IsNullOrEmpty($script:SearchQuery)) { 'Visible' } else { 'Collapsed' }
    if ($script:CurrentCat -ne 'presets') {
        $c.ContentHost.Children.Clear()
        Render-TweakListPage -CategoryId $script:CurrentCat
    }
})

$c.LogBtn.Add_Click({ Show-LogModal })
$c.RunBtn.Add_Click({ Start-SelectedExecution })

$window.Add_Loaded({
    Update-RamWidget
    Update-NetWidget
    Update-ModeVisuals
    $ramTimer.Start()

    if ($SmokeTest -or $ScreenshotPath) {
        $window.UpdateLayout()
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
        Start-Sleep -Milliseconds 350
        $window.UpdateLayout()

        if ($ScreenshotPath) {
            $w = [int][math]::Ceiling($window.ActualWidth)
            $h = [int][math]::Ceiling($window.ActualHeight)
            $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
            $rtb.Render($window)
            $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
            $fs = [System.IO.File]::Open($ScreenshotPath, [System.IO.FileMode]::Create)
            $enc.Save($fs)
            $fs.Close()
            Write-Host "Saved screenshot to $ScreenshotPath (${w}x${h})"
        }
        if ($SmokeTest) {
            Write-Host "SMOKE_TEST_OK | Categories=$($script:Categories.Count) | Presets=$($script:Presets.Count) | Tweaks=$($script:Tweaks.Count)"
            $window.Close()
        }
    }
})

$window.Add_Closed({
    $ramTimer.Stop()
    $script:ExecTimer.Stop()
})

Build-SidebarNav
Apply-Language
$null = $window.ShowDialog()
