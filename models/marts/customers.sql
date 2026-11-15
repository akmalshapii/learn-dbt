with customers as (
    select * from {{ ref('stg_customers') }}
),

orders as (
    select * from {{ ref('stg_orders') }}
),

payments as (
    select * from {{ ref('stg_payments') }}
),

order_totals as (
    select
        order_id,
        sum(amount) as order_amount
    from payments
    group by order_id
),

customer_orders as (
    select
        orders.customer_id,
        min(orders.order_date)             as first_order_date,
        max(orders.order_date)             as most_recent_order_date,
        count(*)                           as number_of_orders,
        sum(order_totals.order_amount)     as lifetime_value
    from orders
    left join order_totals using (order_id)
    group by orders.customer_id
)

select
    customers.customer_id,
    customers.first_name,
    customers.last_name,
    customer_orders.first_order_date,
    customer_orders.most_recent_order_date,
    coalesce(customer_orders.number_of_orders, 0) as number_of_orders,
    coalesce(customer_orders.lifetime_value, 0)   as lifetime_value
from customers
left join customer_orders using (customer_id)
