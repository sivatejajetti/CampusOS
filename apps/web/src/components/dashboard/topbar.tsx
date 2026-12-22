'use client';

import { Bell, Menu } from 'lucide-react';
import { Button } from '@/components/ui/button';

interface TopbarProps {
  title: string;
  onOpenMobileMenu: () => void;
}

export function Topbar({ title, onOpenMobileMenu }: TopbarProps) {
  return (
    <header className="sticky top-0 z-30 flex h-16 shrink-0 items-center justify-between border-b border-slate-200 bg-white/95 px-4 backdrop-blur-xs sm:px-6 lg:px-8">
      <div className="flex items-center gap-3">
        <Button
          variant="ghost"
          size="icon"
          className="lg:hidden"
          aria-label="Open navigation menu"
          onClick={onOpenMobileMenu}
        >
          <Menu className="h-5 w-5" aria-hidden="true" />
        </Button>
        <h1 className="text-lg font-semibold tracking-tight text-slate-900">
          {title}
        </h1>
      </div>

      <div className="flex items-center gap-2 sm:gap-3">
        <Button
          variant="ghost"
          size="icon"
          className="relative"
          aria-label="Notifications"
          title="Notifications (static placeholder)"
        >
          <Bell className="h-5 w-5 text-slate-600" aria-hidden="true" />
          <span
            className="absolute right-2 top-2 h-2 w-2 rounded-full bg-indigo-600 ring-2 ring-white"
            aria-hidden="true"
          />
        </Button>

        <div className="h-6 w-px bg-slate-200" aria-hidden="true" />

        <button
          type="button"
          className="flex cursor-pointer items-center gap-2.5 rounded-lg p-1.5 text-left transition-colors hover:bg-slate-100 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
          aria-label="User profile menu"
        >
          <div className="flex h-8 w-8 items-center justify-center rounded-full bg-indigo-100 text-xs font-semibold text-indigo-700">
            CA
          </div>
          <div className="hidden flex-col leading-tight sm:flex">
            <span className="text-sm font-medium text-slate-900">
              Campus Admin
            </span>
            <span className="text-xs text-slate-500">
              admin@oakridge.edu
            </span>
          </div>
        </button>
      </div>
    </header>
  );
}
