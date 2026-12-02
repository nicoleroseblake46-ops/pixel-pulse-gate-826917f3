import { orderWaitingMessage, supplierGiftCode } from "@/lib/delivery";
import { useEffect, useMemo, useState } from "react";
import { Clock, PackageCheck, PackageX, Copy, Undo2 } from "lucide-react";
import { AppLayout } from "@/components/AppLayout";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter } from "@/components/ui/dialog";
import { Textarea } from "@/components/ui/textarea";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/integrations/supabase/client";
import type { Json } from "@/integrations/supabase/types";
import { copyToClipboard } from "@/lib/clipboard";
import { toast } from "sonner";
import { useAppSettings } from "@/hooks/use-app-settings";

interface DeliveredItem {
  id: string;
  name: string;
  meta: string;
  price: number;
  giftCode?: string;
  waitingMessage: string;
  orderId: string;
  orderedAt: string;
  paymentStatus: string;
  refundStatus: string | null;
}

const getCartItems = (metadata: Json) => {
  if (!metadata || typeof metadata !== "object" || Array.isArray(metadata)) return [] as any[];
  const cartItems = (metadata as any).cart_items;
  if (!Array.isArray(cartItems)) return [];
  return cartItems
    .filter((i) => i && typeof i === "object" && !Array.isArray(i))
    .map((item) => ({
      id: String(item.id ?? "item"),
      name: String(item.name ?? "Purchased item"),
      meta: String(item.meta ?? "Order delivery"),
      price: Number(item.price ?? 0),
      giftCode: supplierGiftCode(item),
      waitingMessage: orderWaitingMessage(item),
    }));
};

const statusCopy = (status: string, hasGiftCode: boolean) => {
  if (status === "confirmed" && hasGiftCode) return { label: "Delivered", Icon: PackageCheck, className: "border-success/40 bg-success/10 text-success" };
  if (status === "confirmed") return { label: "Awaiting code", Icon: Clock, className: "border-primary/40 bg-primary/10 text-primary" };
  if (status === "rejected") return { label: "Unavailable", Icon: PackageX, className: "border-destructive/40 bg-destructive/10 text-destructive" };
  return { label: "Processing", Icon: Clock, className: "border-primary/40 bg-primary/10 text-primary" };
};

const MyOrders = () => {
  const { user } = useAuth();
  const { settings } = useAppSettings();
  const [items, setItems] = useState<DeliveredItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [refundDialogFor, setRefundDialogFor] = useState<string | null>(null);
  const [reason, setReason] = useState("");

  const loadOrders = async () => {
    if (!user) return;
    setLoading(true);
    const { data, error } = await supabase
      .from("payments")
      .select("id, created_at, status, metadata, refund_status")
      .eq("user_id", user.id)
      .order("created_at", { ascending: false });
    if (error) {
      setLoading(false);
      throw error;
    }

    setItems((data ?? []).flatMap((order: any) =>
      getCartItems(order.metadata).map((item) => ({
        ...item,
        orderId: order.id,
        orderedAt: order.created_at,
        paymentStatus: order.status,
        refundStatus: order.refund_status ?? null,
      })),
    ));
    setLoading(false);
  };

  useEffect(() => { loadOrders().catch(() => setLoading(false)); }, [user?.id]);

  const deliveredCount = useMemo(() => items.filter((i) => i.paymentStatus === "confirmed" && i.giftCode).length, [items]);

  const submitRefund = async () => {
    if (!refundDialogFor) return;
    const { error } = await (supabase as any).rpc("request_refund", { _payment_id: refundDialogFor, _reason: reason });
    if (error) toast.error("Refund failed", { description: error.message });
    else { toast.success("Refund requested"); setRefundDialogFor(null); setReason(""); await loadOrders(); }
  };

  return (
    <AppLayout>
      <section className="glass rounded-xl p-4 animate-fade-up md:p-5">
        <div className="mb-4 flex flex-col gap-2 sm:flex-row sm:items-center sm:justify-between">
          <div className="font-mono text-xs uppercase tracking-[0.3em] text-primary">Gift Code Delivery</div>
          <div className="font-mono text-xs text-muted-foreground">{deliveredCount} DELIVERED · {items.length} TOTAL</div>
        </div>

        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Item</TableHead>
              <TableHead>Order</TableHead>
              <TableHead>Price</TableHead>
              <TableHead className="min-w-[260px]">Gift code</TableHead>
              <TableHead>Status</TableHead>
              <TableHead className="text-right">Refund</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {items.map((item) => {
              const s = statusCopy(item.paymentStatus, !!item.giftCode);
              const StatusIcon = s.Icon;
              const canRefund = item.paymentStatus === "confirmed" && !item.refundStatus;
              return (
                <TableRow key={`${item.orderId}-${item.id}`}>
                  <TableCell className="min-w-[200px]">
                    <div className="font-medium">{item.name}</div>
                    <div className="text-xs text-muted-foreground">{item.meta}</div>
                  </TableCell>
                  <TableCell>
                    <div className="font-mono text-xs text-primary">#{item.orderId.slice(0, 8)}</div>
                    <div className="text-xs text-muted-foreground">{new Date(item.orderedAt).toLocaleDateString()}</div>
                  </TableCell>
                  <TableCell className="font-mono font-bold text-primary">${item.price.toFixed(2)}</TableCell>
                  <TableCell>
                    {item.paymentStatus === "confirmed" && item.giftCode ? (
                      <div className="flex items-center gap-2">
                        <code className="block max-w-[320px] whitespace-pre-wrap break-words rounded border border-border bg-secondary/40 px-2 py-1 font-mono text-xs">{item.giftCode}</code>
                        <Button size="icon" variant="ghost" className="h-7 w-7" onClick={async () => { if (!item.giftCode) return; await copyToClipboard(item.giftCode); toast.success("Gift code copied"); }}>
                          <Copy className="h-3.5 w-3.5" />
                        </Button>
                      </div>
                    ) : item.paymentStatus === "confirmed" ? (
                      <span className="whitespace-pre-wrap break-words text-xs text-muted-foreground">{orderWaitingMessage({ delivery_message: item.waitingMessage }, settings.delivery_waiting_message)}</span>
                    ) : (
                      <span className="font-mono text-xs text-muted-foreground">—</span>
                    )}
                  </TableCell>
                  <TableCell>
                    <Badge variant="outline" className={s.className}><StatusIcon className="mr-1 h-3 w-3" />{s.label}</Badge>
                  </TableCell>
                  <TableCell className="text-right">
                    {item.refundStatus ? (
                      <Badge variant="outline" className="font-mono text-[10px] uppercase">{item.refundStatus}</Badge>
                    ) : canRefund ? (
                      <Button size="sm" variant="ghost" onClick={() => setRefundDialogFor(item.orderId)}>
                        <Undo2 className="h-3.5 w-3.5" /> Refund
                      </Button>
                    ) : <span className="text-xs text-muted-foreground">—</span>}
                  </TableCell>
                </TableRow>
              );
            })}
            {!items.length && (
              <TableRow><TableCell colSpan={6} className="py-10 text-center text-muted-foreground">{loading ? "Loading orders..." : "No orders yet."}</TableCell></TableRow>
            )}
          </TableBody>
        </Table>

        <div className="mt-5 flex justify-end">
          <Button variant="secondary" onClick={loadOrders} disabled={loading}>Refresh</Button>
        </div>
      </section>

      <Dialog open={!!refundDialogFor} onOpenChange={(o) => !o && setRefundDialogFor(null)}>
        <DialogContent>
          <DialogHeader><DialogTitle>Request a refund</DialogTitle></DialogHeader>
          <p className="text-sm text-muted-foreground">Tell us why — admins will review and refund to your balance if approved.</p>
          <Textarea value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Gift code not working / wrong item / ..." className="min-h-24" />
          <DialogFooter>
            <Button variant="ghost" onClick={() => setRefundDialogFor(null)}>Cancel</Button>
            <Button onClick={submitRefund}>Submit refund request</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </AppLayout>
  );
};

export default MyOrders;
