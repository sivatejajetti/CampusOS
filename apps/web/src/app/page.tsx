import type { ComponentType } from 'react';
import {
  ArrowRight,
  Award,
  CalendarDays,
  CalendarPlus,
  GraduationCap,
  QrCode,
  UserPlus,
  Users,
} from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { Badge, type BadgeVariant } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from '@/components/ui/card';
import {
  type EventStatusLabel,
  overviewStats,
  type QuickAction,
  quickActions,
  recentEvents,
  type StatMetric,
} from '@/lib/mock-data';

const statIcons: Record<
  StatMetric['icon'],
  ComponentType<{ className?: string }>
> = {
  events: CalendarDays,
  students: GraduationCap,
  clubs: Users,
  certificates: Award,
};

const actionIcons: Record<
  QuickAction['icon'],
  ComponentType<{ className?: string }>
> = {
  'create-event': CalendarPlus,
  'add-club': UserPlus,
  'qr-checkin': QrCode,
  'issue-certs': Award,
};

const statusBadgeVariant: Record<EventStatusLabel, BadgeVariant> = {
  Published: 'default',
  Completed: 'success',
  Draft: 'secondary',
};

export default function OverviewPage() {
  return (
    <DashboardShell title="Overview">
      <div className="space-y-6 lg:space-y-8">
        {/* Welcome section */}
        <section className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
          <div>
            <h2 className="text-2xl font-semibold tracking-tight text-slate-900 sm:text-3xl">
              Welcome back, Campus Admin
            </h2>
            <p className="mt-1.5 text-sm text-slate-600">
              Here is a snapshot of campus activity, clubs, events, and
              verifiable credentials. All figures below use static sample data.
            </p>
          </div>
          <Badge variant="outline" className="w-fit shrink-0 py-1">
            Sample data preview
          </Badge>
        </section>

        {/* Statistic cards */}
        <section
          aria-label="Campus statistics"
          className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4"
        >
          {overviewStats.map((stat) => {
            const Icon = statIcons[stat.icon];

            return (
              <Card key={stat.id} className="transition-shadow hover:shadow-sm">
                <CardContent className="p-5 sm:p-6">
                  <div className="flex items-start justify-between gap-4">
                    <div>
                      <p className="text-sm font-medium text-slate-500">
                        {stat.label}
                      </p>
                      <p className="mt-2 text-2xl font-semibold tracking-tight text-slate-900 sm:text-3xl">
                        {stat.value}
                      </p>
                    </div>
                    <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-indigo-50 text-indigo-600">
                      <Icon className="h-5 w-5" aria-hidden="true" />
                    </div>
                  </div>
                  <p className="mt-3 text-xs text-slate-500">{stat.change}</p>
                </CardContent>
              </Card>
            );
          })}
        </section>

        {/* Recent Events & Quick Actions */}
        <div className="grid grid-cols-1 gap-6 xl:grid-cols-3">
          {/* Recent Events */}
          <Card id="events" className="xl:col-span-2">
            <CardHeader className="flex flex-row items-center justify-between gap-4 space-y-0 border-b border-slate-100">
              <div>
                <CardTitle>Recent Events</CardTitle>
                <CardDescription className="mt-1">
                  Sample campus events across student clubs and departments.
                </CardDescription>
              </div>
              <Button variant="outline" size="sm">
                View all
                <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
              </Button>
            </CardHeader>
            <CardContent className="p-0">
              <div className="overflow-x-auto">
                <table className="w-full min-w-[540px] border-collapse text-left text-sm">
                  <thead>
                    <tr className="border-b border-slate-100 bg-slate-50/70 text-xs font-medium uppercase tracking-wide text-slate-500">
                      <th scope="col" className="px-5 py-3 sm:px-6">
                        Event
                      </th>
                      <th scope="col" className="px-4 py-3">
                        Date
                      </th>
                      <th scope="col" className="px-4 py-3">
                        Registrations
                      </th>
                      <th scope="col" className="px-5 py-3 text-right sm:px-6">
                        Status
                      </th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {recentEvents.map((event) => (
                      <tr
                        key={event.id}
                        className="transition-colors hover:bg-slate-50/80"
                      >
                        <td className="px-5 py-3.5 sm:px-6">
                          <div className="font-medium text-slate-900">
                            {event.title}
                          </div>
                          <div className="mt-0.5 text-xs text-slate-500">
                            {event.club} · {event.venue}
                          </div>
                        </td>
                        <td className="whitespace-nowrap px-4 py-3.5 text-slate-600">
                          {event.date}
                        </td>
                        <td className="whitespace-nowrap px-4 py-3.5 text-slate-600">
                          <span className="font-medium text-slate-900">
                            {event.registered}
                          </span>
                          <span className="text-slate-400">
                            {' '}
                            / {event.capacity}
                          </span>
                        </td>
                        <td className="whitespace-nowrap px-5 py-3.5 text-right sm:px-6">
                          <Badge variant={statusBadgeVariant[event.status]}>
                            {event.status}
                          </Badge>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </CardContent>
          </Card>

          {/* Quick Actions */}
          <Card>
            <CardHeader className="border-b border-slate-100">
              <CardTitle>Quick Actions</CardTitle>
              <CardDescription>
                Common workflows for organizers and admins (UI preview only).
              </CardDescription>
            </CardHeader>
            <CardContent className="space-y-3 p-5 sm:p-6">
              {quickActions.map((action) => {
                const Icon = actionIcons[action.icon];

                return (
                  <button
                    key={action.id}
                    type="button"
                    className="group flex w-full cursor-pointer items-start gap-3.5 rounded-xl border border-slate-200/80 bg-white p-3.5 text-left transition-all hover:border-indigo-200 hover:bg-indigo-50/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
                  >
                    <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-slate-100 text-slate-600 transition-colors group-hover:bg-indigo-100 group-hover:text-indigo-700">
                      <Icon className="h-4 w-4" aria-hidden="true" />
                    </div>
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center justify-between gap-2">
                        <span className="text-sm font-medium text-slate-900">
                          {action.title}
                        </span>
                        <ArrowRight
                          className="h-4 w-4 shrink-0 text-slate-400 transition-transform group-hover:translate-x-0.5 group-hover:text-indigo-600"
                          aria-hidden="true"
                        />
                      </div>
                      <p className="mt-0.5 text-xs text-slate-500">
                        {action.description}
                      </p>
                    </div>
                  </button>
                );
              })}
            </CardContent>
          </Card>
        </div>
      </div>
    </DashboardShell>
  );
}
