export default function BrandLogo({
  className = '',
  iconClassName = 'h-11 w-11',
  tone = 'light',
  brandName,
  logoUrl,
  subtitle,
  brandColor,
}) {
  const textColor = tone === 'dark' ? 'text-slate-900' : 'text-slate-100'
  const subtitleColor = tone === 'dark' ? 'text-slate-500' : 'text-slate-400'

  return (
    <div className={`flex min-w-0 items-center gap-3 ${className}`}>
      <img src={logoUrl || '/brand-mark.svg'} alt="" className={`${iconClassName} shrink-0 rounded-xl object-contain`} />
      <span className="min-w-0">
        <span className={`block whitespace-nowrap font-bold tracking-tight ${textColor}`} style={brandColor ? { color: brandColor } : undefined}>{brandName || 'Attendance Pro'}</span>
        <span className={`hidden text-[10px] uppercase tracking-[0.2em] sm:block ${subtitleColor}`}>{subtitle || 'Enterprise'}</span>
      </span>
    </div>
  )
}
